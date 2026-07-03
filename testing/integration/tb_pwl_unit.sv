// =====================================================================
// File:        testing/integration/tb_pwl_unit.sv
// Owner:       guneet.matharu
// Purpose:     flat cocotb-friendly wrapper around rtl/nvu/pwl_unit.sv
// Depends on:  rtl/common/npe_pkg.sv, rtl/common/handshake_if.sv, rtl/nvu/pwl_unit.sv
// Integration: TOPLEVEL for the GELU integration test
// Tested by:   testing/integration/test_gelu_path.py
// Tools:       verilator, cocotb
// =====================================================================
//
// pwl_unit exposes its I/O through SystemVerilog interfaces (handshake_if), which
// cocotb/Verilator cannot drive/read into. This wrapper instantiates the
// interfaces internally and re-exposes the handshake signals as flat top-level
// ports the testbench can touch.
//
module tb_pwl_unit
    import npe_pkg::*;
(
    input logic                 clk,
    input logic                 rst_n,
    input logic [1:0]           fn_sel,
    input logic [ELEM_W-1:0]    x_data, input logic x_valid, output logic x_ready,
    output logic [ELEM_W-1:0]   y_data, output logic y_valid, input logic y_ready
);
//instantiate the two interfaces, routing clk/rst_n into them
handshake_if #(.DATA_WIDTH(ELEM_W)) x_if (.clk(clk), .rst_n(rst_n));
handshake_if #(.DATA_WIDTH(ELEM_W)) y_if (.clk(clk), .rst_n(rst_n));

// x channel: test is PRODUCER
assign x_if.data    = x_data;
assign x_if.valid   = x_valid;
// pwl_unit drives x_if.ready
assign x_ready      = x_if.ready;
// y channel: test is CONSUMER
// pwl_unit drives y_if.data
assign y_data       = y_if.data;
// pwl_unit drives y_if.valid
assign y_valid      = y_if.valid;
assign y_if.ready   = y_ready;

//instantiate the DUT, handing to modports and table paths
pwl_unit #(
    .GELU_FILE ("../../sw/sim/tables/gelu.hex"),
    .EXP_FILE  ("../../sw/sim/tables/exp.hex"),
    .RSQRT_FILE("../../sw/sim/tables/rsqrt.hex")
) dut (
    .fn_sel (nlin_fns_e'(fn_sel)),
    .x_if   (x_if.consumer),
    .y_if   (y_if.producer)
);

endmodule

