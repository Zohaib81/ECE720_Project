// =====================================================================
// File:        rtl/mem/icu.sv
// Owner:       j782yang
// Purpose:     instruction control unit (paper 5.1): fetches the compiled
//              program, decodes the 8-word instructions, dispatches each to
//              its engine (MRU / MWU / MMU / NVU) and waits for completion
// Depends on:  npe_pkg.sv; program image from sw/compiler/assembler.py
// Integration: the chip-wide sequencer inside npe_top.sv
// Tested by:   testing/integration/test_chain.py + testing/e2e
// Tools:       verilator, cocotb
// =====================================================================
//
// v1 executes strictly IN ORDER: one instruction is dispatched and the ICU
// waits for its done pulse before fetching the next. The paper overlaps
// independent engines (section 7.2.1 softmax/matmul overlap) — that is the
// documented performance gap the software perf model accounts for; the
// functional results are identical.

module icu
  import npe_pkg::*;
#(
    parameter string PROG_FILE = "",
    parameter int    MAX_INSTR = 4096
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        start,          // pulse: begin executing at pc 0
    output logic        halted,         // latches high on OP_HALT
    output logic [31:0] instr_count,    // instructions retired
    // MRU command
    output logic        mru_valid,
    input  logic        mru_ready,
    output logic [EXT_AW-1:0] mru_src,
    output logic [29:0] mru_dst,
    output logic [1:0]  mru_dst_mem,
    output logic [31:0] mru_count,
    input  logic        mru_done,
    // MWU command
    output logic        mwu_valid,
    input  logic        mwu_ready,
    output logic [29:0] mwu_src,
    output logic [EXT_AW-1:0] mwu_dst,
    output logic [31:0] mwu_count,
    input  logic        mwu_done,
    // MMU command
    output logic        mmu_valid,
    input  logic        mmu_ready,
    output logic [29:0] mmu_s0, mmu_s1, mmu_dst,
    output logic [31:0] mmu_m, mmu_n, mmu_k, mmu_imm,
    output logic [7:0]  mmu_flags,
    input  logic        mmu_done,
    // NVU command
    output logic        nvu_valid,
    input  logic        nvu_ready,
    output logic [5:0]  nvu_op,
    output logic [7:0]  nvu_flags,
    output logic [1:0]  nvu_dst_mem,
    output logic [29:0] nvu_dst,
    output logic [1:0]  nvu_s0_mem,
    output logic [29:0] nvu_s0,
    output logic [1:0]  nvu_s1_mem,
    output logic [29:0] nvu_s1,
    output logic [31:0] nvu_m, nvu_n, nvu_imm,
    input  logic        nvu_done
);

    // ---------------- program memory ----------------
    logic [31:0] prog [MAX_INSTR * 8];
    initial begin
        for (int i = 0; i < MAX_INSTR * 8; i++) prog[i] = '0;
        if (PROG_FILE != "") $readmemh(PROG_FILE, prog);
    end

    // ---------------- decode (isa_spec section 2 word layout) ----------------
    logic [31:0] pc;                    // instruction index
    logic [31:0] w [8];
    always_comb
        for (int i = 0; i < 8; i++)
            w[i] = prog[{pc[28:0], 3'b000} + 32'(i)];

    wire opcode_e    d_op    = opcode_e'(w[0][31:26]);
    wire logic [7:0] d_flags = w[0][23:16];
    wire logic [1:0] d_dst_m = w[1][31:30];
    wire logic [29:0] d_dst  = w[1][29:0];
    wire logic [1:0] d_s0_m  = w[2][31:30];
    wire logic [29:0] d_s0   = w[2][29:0];
    wire logic [1:0] d_s1_m  = w[3][31:30];
    wire logic [29:0] d_s1   = w[3][29:0];
    wire logic [31:0] d_M    = w[4];
    wire logic [31:0] d_N    = w[5];
    wire logic [31:0] d_K    = w[6];
    wire logic [31:0] d_imm  = w[7];

    // ---------------- dispatch payloads (combinational) ----------------
    assign mru_src     = EXT_AW'(d_s0);
    assign mru_dst     = d_dst;
    assign mru_dst_mem = d_dst_m;
    assign mru_count   = d_M * d_K;            // LOAD: M x K tile

    assign mwu_src     = d_s0;
    assign mwu_dst     = EXT_AW'(d_dst);
    assign mwu_count   = d_M * d_N;            // STORE: M x N tile

    assign mmu_s0    = d_s0;
    assign mmu_s1    = d_s1;
    assign mmu_dst   = d_dst;
    assign mmu_m     = d_M;
    assign mmu_n     = d_N;
    assign mmu_k     = d_K;
    assign mmu_imm   = d_imm;
    assign mmu_flags = d_flags;

    assign nvu_op      = w[0][31:26];
    assign nvu_flags   = d_flags;
    assign nvu_dst_mem = d_dst_m;
    assign nvu_dst     = d_dst;
    assign nvu_s0_mem  = d_s0_m;
    assign nvu_s0      = d_s0;
    assign nvu_s1_mem  = d_s1_m;
    assign nvu_s1      = d_s1;
    assign nvu_m       = d_M;
    assign nvu_n       = d_N;
    assign nvu_imm     = d_imm;

    // ---------------- sequencer ----------------
    typedef enum logic [2:0] {IDLE, DISPATCH, WAIT, ADVANCE, HALT} st_e;
    st_e st;
    logic [1:0] tgt;   // 0=MRU 1=MWU 2=MMU 3=NVU

    assign mru_valid = (st == DISPATCH) && (tgt == 2'd0);
    assign mwu_valid = (st == DISPATCH) && (tgt == 2'd1);
    assign mmu_valid = (st == DISPATCH) && (tgt == 2'd2);
    assign nvu_valid = (st == DISPATCH) && (tgt == 2'd3);

    logic tgt_ready, tgt_done;
    always_comb begin
        unique case (tgt)
            2'd0: begin tgt_ready = mru_ready; tgt_done = mru_done; end
            2'd1: begin tgt_ready = mwu_ready; tgt_done = mwu_done; end
            2'd2: begin tgt_ready = mmu_ready; tgt_done = mmu_done; end
            default: begin tgt_ready = nvu_ready; tgt_done = nvu_done; end
        endcase
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= IDLE; pc <= '0; halted <= 1'b0; tgt <= '0; instr_count <= '0;
        end else begin
            unique case (st)
                IDLE: if (start) begin
                    pc <= '0; halted <= 1'b0; instr_count <= '0;
                    st <= ADVANCE;
                end
                ADVANCE: begin    // decode prog[pc] and pick a target engine
                    unique case (d_op)
                        OP_HALT:  st <= HALT;
                        OP_NOP:   begin pc <= pc + 1; instr_count <= instr_count + 1; end
                        OP_LOAD:  begin tgt <= 2'd0; st <= DISPATCH; end
                        OP_STORE: begin tgt <= 2'd1; st <= DISPATCH; end
                        OP_MATMUL:begin tgt <= 2'd2; st <= DISPATCH; end
                        default:  begin tgt <= 2'd3; st <= DISPATCH; end  // NVU ops
                    endcase
                end
                DISPATCH: if (tgt_ready) st <= WAIT;
                WAIT: if (tgt_done) begin
                    pc <= pc + 1;
                    instr_count <= instr_count + 1;
                    st <= ADVANCE;
                end
                HALT: halted <= 1'b1;
                default: st <= IDLE;
            endcase
        end
    end

endmodule
