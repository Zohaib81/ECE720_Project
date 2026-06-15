// =====================================================================
// File:        rtl/common/handshake_if.sv
// Owner:       zsaghir
// Purpose:     valid/ready SystemVerilog interface
// Depends on:  npe_pkg.sv
// Integration: used on every module boundary (docs/interfaces.md)
// Tested by:   -
// Tools:       verilator
// =====================================================================

interface handshake_if # (
  parameter int DATA_WIDTH = 512;
)(
  input logic clk,
  input logic rst_n
);
  logic [DATA_WIDTH-1:0] data;
  logic                  valid;
  logic                  ready;
 
  modport producer (output data, output valid, input ready, input clk, rst_n);
  modport consumer (input  data, input  valid, output ready, input clk, rst_n);
endinterface
