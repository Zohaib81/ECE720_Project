// =====================================================================
// File:        testing/integration/tb_npe.sv
// Owner:       sean.hua
// Purpose:     cocotb wrapper around npe_top that passes the file
//              parameters through and exposes top-level test ports
// Depends on:  rtl/top/npe_top.sv (and everything under it)
// Tested by:   is the DUT of test_chain.py and testing/e2e/test_encoder.py
// Tools:       verilator, cocotb
// =====================================================================

module tb_npe
  import npe_pkg::*;
#(
    parameter string PROG_FILE = "",
    parameter string EXT_INIT = "",
    parameter string MPROG_FILE = "",
    parameter string GELU_FILE = "",
    parameter string EXP_FILE = "",
    parameter string RSQRT_FILE = ""
) (
    input  logic clk,
    input  logic rst_n,
    input  logic start,

    output logic halted,
    output logic [31:0] instr_count,

    // External memory debug read port
    input  logic [EXT_AW-1:0] ext_dbg_addr,
    output logic signed [ELEM_W-1:0] ext_dbg_data,

    // MMEM debug read port
    input  logic [MMEM_AW-1:0] mmem_dbg_addr,
    output logic signed [ELEM_W-1:0] mmem_dbg_data,

    // NMEM debug read port
    input  logic [NMEM_AW-1:0] nmem_dbg_addr,
    output logic signed [ELEM_W-1:0] nmem_dbg_data
);

    npe_top #(
        .PROG_FILE(PROG_FILE),
        .EXT_INIT(EXT_INIT),
        .MPROG_FILE(MPROG_FILE),
        .GELU_FILE(GELU_FILE),
        .EXP_FILE(EXP_FILE),
        .RSQRT_FILE(RSQRT_FILE)
    ) u_npe (
        .clk(clk),
        .rst_n(rst_n),
        .start(start),

        .halted(halted),
        .instr_count(instr_count),

        .ext_dbg_addr(ext_dbg_addr),
        .ext_dbg_data(ext_dbg_data),

        .mmem_dbg_addr(mmem_dbg_addr),
        .mmem_dbg_data(mmem_dbg_data),
        
        .nmem_dbg_addr(nmem_dbg_addr),
        .nmem_dbg_data(nmem_dbg_data)
    );

endmodule
