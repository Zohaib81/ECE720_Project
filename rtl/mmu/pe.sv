// =====================================================================
// File:        rtl/mmu/pe.sv
// Owner:       j782yang
// Purpose:     one processing element = 16 MAC products -> adder tree ->
//              K-chunk accumulator (MMU stages 2-4, paper section 5.3)
// Depends on:  mac.sv, adder_tree.sv, npe_pkg.sv
// Integration: x NUM_PE inside mmu_pipeline.sv (each PE owns one output
//              column of the current column block)
// Tested by:   testing/unit/test_pe.py (cocotb + verilator)
// Tools:       verilator, cocotb, gtkwave
// =====================================================================
//
// Each en-cycle consumes one 16-element chunk of the dot product:
//   acc += sum_{i<16} a[i]*b[i]            (Q16.16 in a 48-bit accumulator)
// `clr` starts a new output element (asserted with the first chunk).
// Quantization (stage 5) is NOT here — mmu_pipeline applies bias/scale/round
// once the K loop finishes, per the contract in sw/sim/mmu_model.py.

module pe
  import npe_pkg::*;
#(
    parameter int K = MACS_PER_PE,    // 16 MACs
    parameter int W = ELEM_W
) (
    input  logic                    clk,
    input  logic                    rst_n,
    input  logic                    en,        // consume one chunk
    input  logic                    clr,       // start a new accumulation
    input  logic signed [W-1:0]     a [K],
    input  logic signed [W-1:0]     b [K],
    output logic signed [ACC_W-1:0] acc
);

    logic signed [2*W-1:0] prods [K];

    for (genvar i = 0; i < K; i++) begin : g_mac
        mac u_mac (
            .clk(clk), .rst_n(rst_n),
            .en(1'b0), .clr(1'b0),       // PE accumulates after the tree, not per-MAC
            .a(a[i]), .b(b[i]),
            .prod(prods[i]),
            .acc()                        // unused in the PE datapath
        );
    end

    logic signed [2*W+$clog2(K)-1:0] dot;
    adder_tree #(.N(K), .IW(2 * W)) u_tree (.vin(prods), .sum(dot));

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)   acc <= '0;
        else if (en)  acc <= (clr ? '0 : acc) + ACC_W'(dot);
    end

endmodule
