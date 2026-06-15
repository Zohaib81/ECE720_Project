// =====================================================================
// File:        rtl/nvu/vcu_alu.sv
// Owner:       sean.hua
// Purpose:     vector add/sub/saturating-add/compare/min/max across lanes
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

module vcu_alu 
    import npe_pkg::*;
#(
    parameter int W = MMEM_WIDTH,
    parameter int LANES = VRWIDTH / W;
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
    localparam logic [2:0] OP_ADDS = 3'd6; // y = saturate16(a + b)

    // W-bit value to represent a decimal 1
    localparam logic signed [W-1:0] true_val = {{(W-1){1'b0}}, 1'b1};
    
    // Store output result (combinational)
    logic signed [W-1:0] y_comb [LANES];
    
    // Helper function for saturating add 
    // if x + z overflows positive --> clamp to max signed value
    // if x + z overflows negative --> clamp to min signed value
    // else --> return normal sum
    function automatic logic signed [W-1:0] sat_add(
        input logic signed [W-1:0] x,
        input logic signed [W-1:0] z
    );
        logic signed [W-1:0] sum;
        logic signed [W-1:0] max_val;
        logic signed [W-1:0] min_val;
        begin
            sum = x + z;
            max_val = {1'b0, {(W-1){1'b1}}}; // Largest signed W-bit value (positive)
            min_val = {1'b1, {(W-1){1'b0}}}; // Smallest signed W-bit value (negative)

            // Positive overflow (x and z are positive, but sum becomes negative)
            if ((x[W-1] == 1'b0) && (z[W-1] == 1'b0) && (sum[W-1] == 1'b1)) begin
                sat_add = max_val;
            // Negative overflow (x and z are negative, but sum becomes positive)
            end else if ((x[W-1] == 1'b1) && (z[W-1] == 1'b1) && (sum[W-1] == 1'b0)) begin
                sat_add = min_val;
            // No overflow
            end else begin
                sat_add = sum;
            end
        end
    endfunction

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
                OP_ADDS: y_comb[i] = sat_add(a[i], b[i]);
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