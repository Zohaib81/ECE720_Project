// =====================================================================
// File:        rtl/mmu/mmu_top.sv
// Owner:       j782yang
// Purpose:     MMU control: the (row, column-block, K-chunk) addressing FSM
//              that streams a MATMUL through the PE array (paper 5.3)
// Depends on:  mmu_pipeline.sv, npe_pkg.sv; reads MIB views, writes MMEM
// Integration: commanded by the ICU; npe_top wires the memory ports
// Tested by:   testing/integration/test_mmu_matmul.py — bit-exact vs
//              sw/sim/mmu_model.py across flag combinations
// Tools:       verilator, cocotb
// =====================================================================
//
// dst[M x N] = src0[M x K] x src1[K x N]   (dst always lands in MMEM, 16-bit)
// Loop nest: for r in M: for cb in N/NUM_PE: { preload?; for kc in K/16:
// feed chunk; } quantize+write }. One K-chunk per cycle = NUM_PE*16 MACs/cycle,
// the paper's throughput shape (2048 at full size, section 5.3).
// Constraints (documented in isa_spec): K % 16 == 0, N % NUM_PE == 0.
// TRANSPOSE_B swaps the grid strides: normal  si=N, sp=1 (B is [K x N]);
//                                     transp  si=1, sp=K (B stored [N x K]).

module mmu_top
  import npe_pkg::*;
(
    input  logic                      clk,
    input  logic                      rst_n,
    // command port (flattened; see rtl/docs/interfaces.md)
    input  logic                      cmd_valid,
    output logic                      cmd_ready,
    input  logic [29:0]               s0_addr,      // A base (MIB)
    input  logic [29:0]               s1_addr,      // B base (MIB)
    input  logic [29:0]               dst_addr,     // result base (MMEM)
    input  logic [31:0]               dim_m,
    input  logic [31:0]               dim_n,
    input  logic [31:0]               dim_k,
    input  logic [7:0]                flags,
    input  logic [31:0]               imm,          // bias base / scale shift
    output logic                      done,
    // MIB read views
    output logic [MIB_AW-1:0]         mib_a_base,
    input  logic signed [ELEM_W-1:0]  mib_a_data [MACS_PER_PE],
    output logic [MIB_AW-1:0]         mib_g_base,
    output logic [MIB_AW-1:0]         mib_g_stride_i,
    output logic [MIB_AW-1:0]         mib_g_stride_p,
    input  logic signed [ELEM_W-1:0]  mib_g_data [MACS_PER_PE][NUM_PE],
    output logic [MIB_AW-1:0]         mib_bias_base,
    input  logic signed [ELEM_W-1:0]  mib_bias_data [NUM_PE],
    // MMEM ports
    output logic [MMEM_AW-1:0]        mmem_acc_base,
    input  logic signed [ELEM_W-1:0]  mmem_acc_data [NUM_PE],
    output logic                      mmem_we,
    output logic [MMEM_AW-1:0]        mmem_wbase,
    output logic signed [ELEM_W-1:0]  mmem_wdata [NUM_PE]
);

    typedef enum logic [2:0] {IDLE, CHUNK, WRITE, NEXT, FIN} st_e;
    st_e st;

    // latched command (widened to 32 bits for clean index arithmetic)
    logic [31:0] a0, b0, d0;
    logic [31:0] M, N, K, im;
    logic [7:0]  fl;
    // loop counters
    logic [31:0] r, cb, kc;
    logic [31:0] n_cb, n_kc;

    wire f_bias  = fl[FLG_BIAS];
    wire f_trans = fl[FLG_TRANSPOSE];
    wire f_scale = fl[FLG_SCALE];
    wire f_acc   = fl[FLG_ACC];

    assign cmd_ready = (st == IDLE);

    // ---- MIB view addressing (combinational from counters) ----
    always_comb begin
        mib_a_base     = MIB_AW'(a0 + r * K + kc * MACS_PER_PE);
        if (!f_trans) begin
            // B[K x N]: elem (kc*16+i, cb*NUM_PE+p) = b0 + (kc*16+i)*N + cb*NUM_PE+p
            mib_g_base     = MIB_AW'(b0 + (kc * MACS_PER_PE) * N + cb * NUM_PE);
            mib_g_stride_i = MIB_AW'(N);
            mib_g_stride_p = MIB_AW'(1);
        end else begin
            // B stored [N x K], use B^T: elem = b0 + (cb*NUM_PE+p)*K + kc*16+i
            mib_g_base     = MIB_AW'(b0 + (cb * NUM_PE) * K + kc * MACS_PER_PE);
            mib_g_stride_i = MIB_AW'(1);
            mib_g_stride_p = MIB_AW'(K);
        end
        mib_bias_base  = MIB_AW'(im + cb * NUM_PE);
        mmem_acc_base  = MMEM_AW'(d0 + r * N + cb * NUM_PE);
    end

    // ---- datapath ----
    logic signed [ELEM_W-1:0] out_q [NUM_PE];
    mmu_pipeline u_dp (
        .clk(clk), .rst_n(rst_n),
        .chunk_en(st == CHUNK),
        .chunk_clr(st == CHUNK && kc == 0),
        .a_chunk(mib_a_data),
        .b_grid(mib_g_data),
        .preload_en(f_acc),
        .preload(mmem_acc_data),
        .bias_en(f_bias),
        .bias(mib_bias_data),
        .scale_shift(f_scale ? im[4:0] : 5'd0),
        .out_q(out_q)
    );

    assign mmem_we    = (st == WRITE);
    assign mmem_wbase = MMEM_AW'(d0 + r * N + cb * NUM_PE);
    assign mmem_wdata = out_q;

    // ---- FSM ----
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= IDLE; done <= 1'b0;
            a0 <= '0; b0 <= '0; d0 <= '0; M <= '0; N <= '0; K <= '0;
            im <= '0; fl <= '0; r <= '0; cb <= '0; kc <= '0; n_cb <= '0; n_kc <= '0;
        end else begin
            done <= 1'b0;
            unique case (st)
                IDLE: if (cmd_valid) begin
                    a0 <= 32'(s0_addr); b0 <= 32'(s1_addr); d0 <= 32'(dst_addr);
                    M <= dim_m; N <= dim_n; K <= dim_k; im <= imm; fl <= flags;
                    n_cb <= dim_n / NUM_PE; n_kc <= dim_k / MACS_PER_PE;
                    r <= '0; cb <= '0; kc <= '0;
                    st <= CHUNK;
                end
                CHUNK: begin
                    if (kc == n_kc - 1) st <= WRITE;
                    kc <= kc + 1;
                end
                WRITE: begin     // out_q is valid: accs registered after last chunk
                    st <= NEXT;
                end
                NEXT: begin
                    kc <= '0;
                    if (cb == n_cb - 1) begin
                        cb <= '0;
                        if (r == M - 1) st <= FIN;
                        else begin r <= r + 1; st <= CHUNK; end
                    end else begin
                        cb <= cb + 1; st <= CHUNK;
                    end
                end
                FIN: begin done <= 1'b1; st <= IDLE; end
                default: st <= IDLE;
            endcase
        end
    end

endmodule
