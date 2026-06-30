// =====================================================================
// File:        rtl/nvu/vcu_reduce.sv
// Owner:       sean.hua
// Purpose:     reduce a vector of LANES elements to one scalar (SUM or MAX)
// Depends on:  npe_pkg.sv later (Week 2: local params)
// Integration: instanced inside rtl/nvu/vcu.sv (zsaghir); feeds softmax (SUM of exps) and layernorm (SUM for the mean) - §6.5
// Tested by:   testing/unit/test_vcu_reduce.py (cocotb + verilator) - guneet
// Tools:       verilator, cocotb, gtkwave
// =====================================================================
//
// This block reduces a vector into one scalar value
// Initial assumptions:
// - 8 lanes
// - 16-bit signed input elements
// - output width is widened to reduce SUM overflow risk
// - 1-cycle registered output
// - synchronous active-low reset
//
// To-do:
// - Replace local opcodes/params with npe_pkg.sv once finalized
// - Confirm output width and signedness with interface/testbench

module vcu_reduce 
    import npe_pkg::*;
#(
    parameter int W = MMEM_WIDTH,
    parameter int LANES = VRWIDTH / W,
    parameter int OW = W + $clog2(LANES) // extra output bits to prevent overflow from SUM
) (
    input logic clk,
    input logic rst_n,
    input logic in_valid,
    input logic op, // 0 = SUM, 1 = MAX
    input logic signed [W-1:0] vin [LANES], // input vector
    output logic signed [OW-1:0] out, // scalar value output
    output logic out_valid // valid output (1-cycle latency)
);

    // Temporary operation encodings
    localparam logic OP_SUM = 1'b0;
    localparam logic OP_MAX = 1'b1;

    // Helper function for sign-extension from W bits to OW bits
    function automatic logic signed [OW-1:0] sign_extend_lane(input logic signed [W-1:0] x);
        sign_extend_lane = {{(OW-W){x[W-1]}}, x};
    endfunction

    // Store output (combinational)
    logic signed [OW-1:0] out_comb;
    
    // Compute SUM/MAX (combinational)
    always_comb begin
        // SUM
        if (op == OP_SUM) begin
            out_comb = '0;

            // Accumulate all LANES of vin and after sign-extending
            for (int i = 0; i < LANES; i++) begin
                out_comb = out_comb + sign_extend_lane(vin[i]);
            end
        // MAX
        end else begin
            // Start with first element
            out_comb = sign_extend_lane(vin[0]);

            // Find max element across all LANES
            for (int i = 1; i < LANES; i++) begin
                out_comb = (sign_extend_lane(vin[i]) > out_comb)? sign_extend_lane(vin[i]) : out_comb;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Clear output valid signal
            out_valid <= 1'b0;

            // Clear output register
            out <= '0;
        end else begin
            // Set output valid signal
            out_valid <= in_valid;

            // Register output
            out <= out_comb;
        end
    end
endmodule
