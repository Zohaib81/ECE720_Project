// =====================================================================
// File:        rtl/nvu/vcu_mult.sv
// Owner:       sean.hua
// Purpose:     element-wise signed vector multiplication
// Depends on:  npe_pkg.sv
// Integration: into vcu.sv (zsaghir)
// Tested by:   testing/unit/test_vcu_mult.py
// Tools:       verilator, cocotb, gtkwave
// =====================================================================
//
// Multiplies two W-bit signed vectors element-wise and the result keeps the full 2W-bit width
//
// Initial assumptions:
// - 8 lanes
// - 16-bit signed elements
// - 1-cycle registered output
// - synchronous active-low reset

module vcu_mult 
    import npe_pkg::*;
#(
    parameter int W = MMEM_WIDTH, // input width
    parameter int LANES = VRWIDTH / W,
    parameter int OUT_W = 2 * W // output width (multiplication result needs 2*W bits to prevent overflow)
) (
    input logic clk,
    input logic rst_n,
    input logic in_valid, // input valid signal
    input  logic signed [W-1:0] a [LANES], 
    input  logic signed [W-1:0] b [LANES],
    output logic signed [OUT_W-1:0] y [LANES], // multiplication result
    output logic out_valid // output valid signal (1-cycle latency)
);

    // Store multiplication result (combinational)
    logic signed [OUT_W-1:0] y_comb [LANES];

    // Compute elementwise vector multiplication (combinational)
    always_comb begin
        for (int i = 0; i < LANES; i++) begin
            y_comb[i] = a[i] * b[i];
        end
    end

    // Sequential behaviour
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Clear output valid signal
            out_valid <= 1'b0;

            // Clear result register
            for (int i = 0; i < LANES; i++) begin
                y[i] <= '0;
            end
        end else begin
            // Set output valid signal
            out_valid <= in_valid;

            // Register output
            for (int i = 0; i < LANES; i++) begin
                y[i] <= y_comb[i];
            end
        end
    end
endmodule
