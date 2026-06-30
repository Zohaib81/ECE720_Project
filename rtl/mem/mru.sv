// =====================================================================
// File:        rtl/mem/mru.sv
// Owner:       j782yang
// Purpose:     memory read unit (paper 5.2): copies LOAD tiles from external
//              memory into MIB (or NMEM), BUS_ELEMS elements per cycle
// Depends on:  npe_pkg.sv
// Integration: commanded by the ICU (LOAD); reads ext_mem_model, writes the
//              mib/nmem bus ports
// Tested by:   testing/integration/test_mmu_matmul.py (preload path) + e2e
// Tools:       verilator, cocotb
// =====================================================================
//
// LOAD semantics (sw/docs/isa_spec.md 3.1): flat copy of dim_m * dim_k
// elements, row-major contiguous on both sides. The FSM streams BUS_ELEMS
// per cycle with a masked tail beat. Pipelined deeper-latency DRAM modeling
// (the course FAQ's randomized latency) can wrap the rd port later.

module mru
  import npe_pkg::*;
(
    input  logic                      clk,
    input  logic                      rst_n,
    // command (from ICU)
    input  logic                      cmd_valid,
    output logic                      cmd_ready,
    input  logic [EXT_AW-1:0]         src_addr,
    input  logic [29:0]               dst_addr,
    input  logic [1:0]                dst_mem,      // MEM_MIB or MEM_NMEM
    input  logic [31:0]               count,        // elements to move
    output logic                      done,         // 1-cycle pulse
    // external memory read port
    output logic [EXT_AW-1:0]         ext_rd_base,
    input  logic signed [ELEM_W-1:0]  ext_rd_data [BUS_ELEMS],
    // destination bus write ports
    output logic                      mib_we,
    output logic [MIB_AW-1:0]         mib_base,
    output logic [BUS_ELEMS-1:0]      mib_lane_en,
    output logic signed [ELEM_W-1:0]  mib_wdata [BUS_ELEMS],
    output logic                      nmem_we,
    output logic [NMEM_AW-1:0]        nmem_base,
    output logic signed [ELEM_W-1:0]  nmem_wdata [LANES]
);

    typedef enum logic [1:0] {IDLE, COPY, FIN} st_e;
    st_e st;
    logic [31:0] remaining;
    logic [EXT_AW-1:0] src_cur;
    logic [29:0]       dst_cur;
    logic [1:0]        dmem;

    assign cmd_ready = (st == IDLE);
    assign ext_rd_base = src_cur;

    always_comb begin
        mib_we   = 1'b0;
        mib_base = MIB_AW'(dst_cur);
        nmem_we  = 1'b0;
        nmem_base = NMEM_AW'(dst_cur);
        for (int i = 0; i < BUS_ELEMS; i++) begin
            mib_wdata[i]  = ext_rd_data[i];
            mib_lane_en[i] = (32'(i) < remaining);
        end
        for (int i = 0; i < LANES; i++)
            nmem_wdata[i] = (i < BUS_ELEMS) ? ext_rd_data[i] : '0;
        if (st == COPY) begin
            mib_we  = (dmem == MEM_MIB);
            nmem_we = (dmem == MEM_NMEM) && (remaining >= 32'(LANES));
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= IDLE; done <= 1'b0; remaining <= '0;
            src_cur <= '0; dst_cur <= '0; dmem <= '0;
        end else begin
            done <= 1'b0;
            unique case (st)
                IDLE: if (cmd_valid) begin
                    src_cur <= src_addr; dst_cur <= dst_addr;
                    remaining <= count; dmem <= dst_mem;
                    st <= (count == 0) ? FIN : COPY;
                end
                COPY: begin
                    if (remaining <= 32'(BUS_ELEMS)) begin
                        remaining <= '0;
                        st <= FIN;
                    end else begin
                        remaining <= remaining - 32'(BUS_ELEMS);
                        src_cur <= src_cur + EXT_AW'(BUS_ELEMS);
                        dst_cur <= dst_cur + 30'(BUS_ELEMS);
                    end
                end
                FIN: begin
                    done <= 1'b1;
                    st <= IDLE;
                end
                default: st <= IDLE;
            endcase
        end
    end

endmodule
