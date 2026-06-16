// =====================================================================
// File:        rtl/mmu/mac.sv
// Owner:       j782yang
// Purpose:     multiply-accumulate primitive: combinational product +
//              registered accumulator (paper section 5.3)
// Depends on:  npe_pkg.sv
// Integration: x16 inside pe.sv (PE uses the comb `prod` outputs into the
//              adder tree; the per-PE accumulate stage lives in pe.sv)
// Tested by:   testing/unit/test_mac.py (cocotb + verilator)
// Tools:       verilator, cocotb, gtkwave
// =====================================================================
//
// 16-bit mode only in v1. The paper's 8-bit mode packs two 8-bit multiplies
// into one DSP slice (section 5.3) — that lands as a parameter extension in
// week 8 if schedule allows; the interface already carries full-width ops.

module mac
  import npe_pkg::*;
#(
    parameter int W  = ELEM_W,        // operand width (Q8.8)
    parameter int AW = 2 * ELEM_W     // product width (Q16.16)
) (
    input  logic                 clk,
    input  logic                 rst_n,
    input  logic                 en,       // accumulate prod this cycle
    input  logic                 clr,      // reset accumulator (start new dot)
    input  logic signed [W-1:0]  a,
    input  logic signed [W-1:0]  b,
    output logic signed [AW-1:0] prod,     // combinational a*b (Q16.16)
    output logic signed [ACC_W-1:0] acc    // registered running sum
);

    assign prod = a * b;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)   acc <= '0;
        else if (clr) acc <= '0;
        else if (en)  acc <= acc + ACC_W'(prod);
    end

endmodule
