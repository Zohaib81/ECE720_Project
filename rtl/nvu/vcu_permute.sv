// =====================================================================
// File:        rtl/nvu/vcu_permute.sv
// Owner:       sean.hua
// Purpose:     vector permute across lanes: rotate left, rotate right, reverse
// Depends on:  npe_pkg.sv
// Integration: instanced inside vcu.sv (zsaghir)
// Tested by:   testing/unit/test_vcu_permute.py
// Tools:       verilator, cocotb, gtkwave
// =====================================================================
//
// This block reorders elements within a vector.
//
// Operations:
// - ROTL: rotate vector lanes left by amt
// - ROTR: rotate vector lanes right by amt
// - REV:  reverse vector lane order
//
// This block does not load/store memory. Strided/indexed memory access belongs in the LSU. 
// This block only permutes lanes already inside the VCU datapath.

module vcu_permute 
    import npe_pkg::*;
#(
    parameter int W = MMEM_WIDTH,
    parameter int LANES = VRWIDTH / W    
) (
    input logic clk,
    input logic rst_n,
    input logic in_valid,
    input logic [1:0] op, // 0 = ROTL, 1 = ROTR, 2 = REV
    input logic [$clog2(LANES)-1:0] amt, // rotate amount
    input logic signed [W-1:0] a [LANES],
    output logic signed [W-1:0] y [LANES],
    output logic out_valid
);
    // Temporary operation encodings
    localparam logic [1:0] OP_ROTL = 2'd0;
    localparam logic [1:0] OP_ROTR = 2'd1;
    localparam logic [1:0] OP_REV = 2'd2;

    // Store permute result (combinational)
    logic signed [W-1:0] y_comb [LANES];

    // Compute lane permutation
    always_comb begin
        for (int i = 0; i < LANES; i++) begin
            unique case (op)
                // Rotate left: [a0,a1,a2,a3] with amt=1 -> [a1,a2,a3,a0]
                OP_ROTL: y_comb[i] = a[(i + int'(amt)) % LANES]; 

                // Rotate right: [a0,a1,a2,a3] with amt=1 -> [a3,a0,a1,a2]
                OP_ROTR: y_comb[i] = a[(i + LANES - int'(amt)) % LANES];

                // Reverse: [a0,a1,a2,a3] -> [a3,a2,a1,a0]
                OP_REV: y_comb[i] = a[LANES - 1 - i];

                // Pass-through for invalid op
                default: y_comb[i] = a[i];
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
