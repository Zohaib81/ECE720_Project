// =====================================================================
// File:        rtl/nvu/vcu_shift.sv
// Owner:       sean.hua
// Purpose:     shifts for precision alignment
// Depends on:  npe_pkg.sv
// Integration: into vcu.sv (zsaghir)
// Tested by:   testing/unit/test_vcu_shift.py
// Tools:       verilator, cocotb, gtkwave
// =====================================================================
//
// Shifts every lane of the input vector by the same amount depending on the ops:
//   op=0 (SLL) : shift left logical -> scale up
//   op=1 (SRA) : shift right arithmetic -> scale down while preserving sign
//
// Initial assumptions:
// - 8 lanes
// - 16-bit signed elements
// - 1-cycle registered output
// - synchronous active-low reset

module vcu_shift 
    import npe_pkg::*;
#(
    parameter int W = MMEM_WIDTH,
    parameter int LANES = VRWIDTH / W,
) (
    input logic clk,
    input logic rst_n,
    input logic in_valid,
    input logic op, // 0 = SHL, 1 = ASHR
    input logic [$clog2(W)-1:0] shamt, // shift amount (0 to W-1)
    input logic signed [W-1:0] vin [LANES],
    output logic signed [W-1:0] y [LANES],
    output logic out_valid 
);

    localparam logic OP_SLL = 1'b0; // op = 0 (SLL)
    localparam logic OP_SRA = 1'b1; // op = 1 (SRA)

    // Store shift result (combinational)
    logic signed [W-1:0] y_comb [LANES];

    // Compute shift (combinational)
    always_comb begin
        for (int i = 0; i < LANES; i++) begin
            y_comb[i] = (op == OP_SLL)? vin[i] <<< shamt : vin[i] >>> shamt;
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
