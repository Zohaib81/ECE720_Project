// =====================================================================
// File:        rtl/nvu/vcu_alu.sv
// Owner:       sean.hua
// Purpose:     vector add/sub/compare/min/max across lanes
// Depends on:  npe_pkg.sv later (Week 2: local params)
// Integration: instanced inside rtl/nvu/vcu.sv (zsaghir)
// Tested by:   testing/unit/test_vcu_alu.py (cocotb + verilator) - guneet
// Tools:       verilator, cocotb, gtkwave
// =====================================================================

// One SIMD-style operation applies the same ALU operation across all lanes
//
// Initial assumptions:
// - 8 lanes
// - 16-bit signed elements
// - 1-cycle registered output
// - comparison outputs are 16-bit values: 1 for true, 0 for false
// - synchronous active-low reset
//
// To-do:
// - Replace opcodes with npe_pkg.sv
// - Confirm signedness and compare output format with testbench/interface
// - Extend to multi-precision support once shared package/interface is finalized

module vcu_alu #(
    parameter int LANES = 8,
    parameter int W = 16
) (
    input logic clk,
    input logic rst_n,
    input logic in_valid, 
    input logic [2:0] op,
    input logic signed [W-1:0] a [LANES],
    input logic signed [W-1:0] b [LANES],
    output logic signed [W-1:0] y [LANES],
    output logic out_valid // output valid signal (1-cycle latency)
);

    // Temporary operation encodings
    localparam logic [2:0] OP_ADD = 3'd0;  // y = a + b
    localparam logic [2:0] OP_SUB = 3'd1;  // y = a - b
    localparam logic [2:0] OP_MIN = 3'd2;  // y = min(a, b)   (signed)
    localparam logic [2:0] OP_MAX = 3'd3;  // y = max(a, b)   (signed)
    localparam logic [2:0] OP_EQ  = 3'd4;  // y = (a == b) ? 1 : 0
    localparam logic [2:0] OP_GT  = 3'd5;  // y = (a >  b) ? 1 : 0   (signed)

    // W-bit value to represent a decimal 1
    localparam logic signed [W-1:0] true_val = {{(W-1){1'b0}}, 1'b1};
    
    // Store output result (combinational)
    logic signed [W-1:0] y_comb [LANES];

    // Compute output result based on opcode (combinational)
    always_comb begin
        for (int i = 0; i < LANES; i++) begin
            unique case (op)
                OP_ADD: y_comb[i] = a[i] + b[i];
                OP_SUB: y_comb[i] = a[i] - b[i];
                OP_MIN: y_comb[i] = (a[i] < b[i])? a[i] : b[i];
                OP_MAX: y_comb[i] = (a[i] > b[i])? a[i] : b[i];
                OP_EQ: y_comb[i] = (a[i] == b[i])? true_val : '0;
                OP_GT: y_comb[i] = (a[i] > b[i])? true_val : '0;
                default: y_comb[i] = '0;
            endcase
        end
    end

    // Sequential behaviour
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Clear output valid signal
            out_valid <= 1'b0;
            // Clear output register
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