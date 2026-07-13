// =====================================================================
// File:        rtl/nvu/vrf.sv
// Owner:       zsaghir
// Purpose:     32 x VRWIDTH vector register file with 8 logical reads
//              and 4 logical writes for LSU + three VCU slots
// =====================================================================
import npe_pkg::*;

module vrf (
  input  logic clk,

  input  logic [ADDRWIDTH-1:0] raddr0,
  input  logic [ADDRWIDTH-1:0] raddr1,
  input  logic [ADDRWIDTH-1:0] raddr2,
  input  logic [ADDRWIDTH-1:0] raddr3,
  input  logic [ADDRWIDTH-1:0] raddr4,
  input  logic [ADDRWIDTH-1:0] raddr5,
  input  logic [ADDRWIDTH-1:0] raddr6,
  input  logic [ADDRWIDTH-1:0] raddr7,

  output logic [VRWIDTH-1:0] rdata0,
  output logic [VRWIDTH-1:0] rdata1,
  output logic [VRWIDTH-1:0] rdata2,
  output logic [VRWIDTH-1:0] rdata3,
  output logic [VRWIDTH-1:0] rdata4,
  output logic [VRWIDTH-1:0] rdata5,
  output logic [VRWIDTH-1:0] rdata6,
  output logic [VRWIDTH-1:0] rdata7,

  input  logic                 wen0,
  input  logic [ADDRWIDTH-1:0] waddr0,
  input  logic [VRWIDTH-1:0]   wdata0,
  input  logic                 wen1,
  input  logic [ADDRWIDTH-1:0] waddr1,
  input  logic [VRWIDTH-1:0]   wdata1,
  input  logic                 wen2,
  input  logic [ADDRWIDTH-1:0] waddr2,
  input  logic [VRWIDTH-1:0]   wdata2,
  input  logic                 wen3,
  input  logic [ADDRWIDTH-1:0] waddr3,
  input  logic [VRWIDTH-1:0]   wdata3
);

  logic [VRWIDTH-1:0] regs [0:NUM_VREGS-1];

  initial begin
    for (int i = 0; i < NUM_VREGS; i++)
      regs[i] = '0;
  end

  // Combinational logical read ports. This also permits same-cycle VLIW
  // operand selection without an unmodelled BRAM read latency.
  assign rdata0 = regs[raddr0];
  assign rdata1 = regs[raddr1];
  assign rdata2 = regs[raddr2];
  assign rdata3 = regs[raddr3];
  assign rdata4 = regs[raddr4];
  assign rdata5 = regs[raddr5];
  assign rdata6 = regs[raddr6];
  assign rdata7 = regs[raddr7];

  // Four logical write ports. If two ports target the same register in one
  // cycle, the numerically later port has priority (wen3 highest).
  always_ff @(posedge clk) begin
    if (wen0) regs[waddr0] <= wdata0;
    if (wen1) regs[waddr1] <= wdata1;
    if (wen2) regs[waddr2] <= wdata2;
    if (wen3) regs[waddr3] <= wdata3;
  end

endmodule
