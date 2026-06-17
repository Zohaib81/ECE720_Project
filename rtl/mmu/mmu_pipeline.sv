// =====================================================================
// File:        rtl/mmu/mmu_pipeline.sv
// Owner:       j782yang
// Purpose:     the MMU datapath: NUM_PE processing elements + the stage-5
//              post-processing (bias / scale / round / saturate) of paper 5.3
// Depends on:  pe.sv (mac.sv, adder_tree.sv), npe_pkg.sv
// Integration: instanced by mmu_top.sv, which runs the addressing FSM
// Tested by:   testing/integration/test_mmu_matmul.py (through mmu_top)
// Tools:       verilator, cocotb
// =====================================================================
//
// Stages (paper 5.3): data selection happens in mmu_top/mib (the read views);
// stage 2 (inner product) + 3 (adder tree) + 4 (accumulate) live inside the
// PEs; stage 5 (quantization) is the comb block below, applying the EXACT
// golden post-processing of sw/sim/mmu_model.py:
//   acc -> (+ bias<<8) -> (>>> scale) -> round-half-up >>8 -> saturate int16.

module mmu_pipeline
  import npe_pkg::*;
(
    input  logic                       clk,
    input  logic                       rst_n,
    // chunk feed (one K-chunk for all PEs per cycle)
    input  logic                       chunk_en,
    input  logic                       chunk_clr,    // first chunk of an output
    input  logic signed [ELEM_W-1:0]   a_chunk [MACS_PER_PE],
    input  logic signed [ELEM_W-1:0]   b_grid  [MACS_PER_PE][NUM_PE],
    // accumulator preload (ACC_EN): dst<<8 added on the first chunk
    input  logic                       preload_en,
    input  logic signed [ELEM_W-1:0]   preload [NUM_PE],
    // stage-5 controls
    input  logic                       bias_en,
    input  logic signed [ELEM_W-1:0]   bias [NUM_PE],
    input  logic [4:0]                 scale_shift,
    // quantized output column-block
    output logic signed [ELEM_W-1:0]   out_q [NUM_PE]
);

    // per-PE b operand slice
    logic signed [ELEM_W-1:0] b_pe [NUM_PE][MACS_PER_PE];
    always_comb
        for (int p = 0; p < NUM_PE; p++)
            for (int i = 0; i < MACS_PER_PE; i++)
                b_pe[p][i] = b_grid[i][p];

    logic signed [ACC_W-1:0] acc [NUM_PE];

    for (genvar p = 0; p < NUM_PE; p++) begin : g_pe
        pe u_pe (
            .clk(clk), .rst_n(rst_n),
            .en(chunk_en), .clr(chunk_clr),
            .a(a_chunk), .b(b_pe[p]),
            .acc(acc[p])
        );
    end

    // NOTE on preload: pe.sv clears to zero on clr; the ACC_EN preload is
    // injected by adding (preload << FRAC) here at stage 5 instead — same
    // arithmetic, keeps the PE primitive untouched.
    always_comb begin
        automatic logic signed [ACC_W-1:0] t;
        for (int p = 0; p < NUM_PE; p++) begin
            t = acc[p];
            if (preload_en) t = t + (ACC_W'(preload[p]) <<< FRAC);
            if (bias_en)    t = t + (ACC_W'(bias[p]) <<< FRAC);
            if (scale_shift != 0) t = t >>> scale_shift;
            t = (t + (ACC_W'(1) <<< (FRAC - 1))) >>> FRAC;   // round half up
            out_q[p] = sat16(t);
        end
    end

endmodule
