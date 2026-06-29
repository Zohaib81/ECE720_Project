// =====================================================================
// File:        rtl/nvu/vrf.sv
// Owner:       zsaghir
// Purpose:     vector register file: 32 regs, VRWIDTH, 8 ports
// Depends on:  npe_pkg.sv
// Integration: inside nvu_top
// Tested by:   verif/unit/test_vrf.py
// Tools:       verilator, cocotb, gtkwave
// =====================================================================
import npe_pkg::*; 

module vrf (
  input logic                 clk,
  
  input logic [ADDRWIDTH-1:0] vec_r_addr,
  input logic [ADDRWIDTH-1:0] vec_w_addr,
  input logic [VR_WIDTH-1:0]  vec_w_data,
  input logic                 wen,
  
  output logic [VRWIDTH-1:0]  vec_r_data
);

//===========================================
// - Vector Register File is a 1R/1W BRAM
// - BRAM uses registered reads / writes
// - Allow for simultaneous reads and writes
//===========================================

logic [VR_WIDTH-1:0] vec_regFile [0:ADDRWIDTH-1]; // Initialize register memory

// Initialize all registers with 0 value - no need for reset signal
initial begin
  for (int i = 0; i < ADDRWIDTH; i++)
    vec_regFile[i] <= '0;
end

// Read from VRF
always @(posedge clk) begin
  vec_r_data <= vec_regFile[vec_r_addr];
end

// Write to VRF
always @(posedge clk) begin
  if (wen)
    vec_regFile[vec_w_addr] <= vec_w_data;
end


endmodule
