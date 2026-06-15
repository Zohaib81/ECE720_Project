// =====================================================================
// File:        rtl/nvu/scu.sv
// Owner:       sean.hua
// Purpose:     scalar compute unit - SDIV/SMUL/SADD (paper section 6.6)
// Depends on:  npe_pkg.sv
// Integration: inside vcu.sv, driven by MPC's scalar micro-ops
// Tested by:   testing/unit/test_scu.py
// Tools:       verilator, cocotb, gtkwave
// =====================================================================

module scu 
    import npe_pkg::*;
(
    input logic clk,
    input logic rst_n,
    input logic start,
    input logic [1:0] op, // 0=SDIV 1=SMUL 2=SADD
    input logic signed [SREG_W-1:0] a,
    input logic signed [SREG_W-1:0] b, 
    input logic [5:0] shamt,
    output logic signed [SREG_W-1:0] out,
    output logic busy,
    output logic done // 1-cycle pulse
);

    // Operation encodings
    localparam logic [1:0] OP_SDIV = 2'd0;
    localparam logic [1:0] OP_SMUL = 2'd1;
    localparam logic [1:0] OP_SADD = 2'd2;

    // Divider state (numerator is fixed: 1 << 23)
    logic [4:0] bit_cnt;
    logic [31:0] rem;
    logic [23:0] quo;
    logic dividing;

    // Multiply datapath
    logic signed [63:0] prod, rounded;
    always_comb begin
        prod = 64'(a) * 64'(b);
        if (shamt == 0) begin
            rounded = prod;
        end else begin
            rounded = (prod + (64'sd1 <<< (shamt - 1))) >>> shamt;
        end
    end

endmodule
