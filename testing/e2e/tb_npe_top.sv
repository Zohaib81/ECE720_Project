// =====================================================================
// File:        testing/e2e/tb_npe_top.sv
// Owner:       sean.hua
// Purpose:     top-level cocotb wrapper around npe_top with HDL-generated
//              clock and debug-port access for end-to-end encoder testing
// Depends on:  rtl/top/npe_top.sv (and everything under it)
// Tested by:   is the DUT of test_chain.py and testing/e2e/test_encoder.py
// Tools:       verilator, cocotb
// =====================================================================

module tb_npe_top (
  input  logic rst_n,
  input  logic start,

  input  logic [npe_pkg::EXT_AW-1:0]  ext_dbg_addr,
  output logic signed [npe_pkg::ELEM_W-1:0] ext_dbg_data,

  input  logic [npe_pkg::MMEM_AW-1:0] mmem_dbg_addr,
  output logic signed [npe_pkg::ELEM_W-1:0] mmem_dbg_data,

  input  logic [npe_pkg::NMEM_AW-1:0] nmem_dbg_addr,
  output logic signed [npe_pkg::ELEM_W-1:0] nmem_dbg_data,

  output logic halted,
  output logic [31:0] instr_count
);
  import npe_pkg::*;

  logic clk;

  // Only the clock is generated in HDL. All command/debug controls are
  // top-level input ports, which Cocotb can drive reliably through VPI.
  initial clk = 1'b0;
  always #5 clk = ~clk;

  npe_top #(
    .PROG_FILE ("../../sw/compiler/build/program.hex"),
    .EXT_INIT  ("../../sw/compiler/build/ext_mem.hex"),
    .MPROG_FILE("../../sw/compiler/build/nvu_prog.hex"),
    .GELU_FILE ("../../sw/sim/tables/gelu.hex"),
    .EXP_FILE  ("../../sw/sim/tables/exp.hex"),
    .RSQRT_FILE("../../sw/sim/tables/rsqrt.hex")
  ) u_dut (
    .clk          (clk),
    .rst_n        (rst_n),
    .start        (start),
    .halted       (halted),
    .instr_count  (instr_count),
    .ext_dbg_addr (ext_dbg_addr),
    .ext_dbg_data (ext_dbg_data),
    .mmem_dbg_addr(mmem_dbg_addr),
    .mmem_dbg_data(mmem_dbg_data),
    .nmem_dbg_addr(nmem_dbg_addr),
    .nmem_dbg_data(nmem_dbg_data)
  );

endmodule
