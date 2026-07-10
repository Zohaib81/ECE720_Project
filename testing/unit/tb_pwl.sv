// =====================================================================
// File:        testing/unit/tb_pwl.sv
// Owner:       guneet.matharu
// Purpose:     flat cocotb-friendly wrapper around rtl/nvu/pwl_unit.sv
// Depends on:  rtl/common/npe_pkg.sv, rtl/common/handshake_if.sv, rtl/nvu/pwl_unit.sv
// Integration: TOPLEVEL for the pwl_unit unit test
// Tested by:   testing/unit/test_pwl_unit.py
// Tools:       verilator, cocotb
// =====================================================================
//
// pwl_unit exposes its I/O through SystemVerilog interfaces (handshake_if), which
// cocotb/Verilator cannot drive or read into. This wrapper instantiates the
// interfaces internally and re-exposes their signals as flat top-level ports.
//
// x channel: the test is the PRODUCER (drives x_data/x_valid, reads x_ready)
// y channel: the test is the CONSUMER (reads y_data/y_valid, drives y_ready)
//
module tb_pwl
    import npe_pkg::*;
(
    input  logic              clk,
    input  logic              rst_n,
    input  logic [1:0]        fn_sel,     // nlin_fns_e: GELU=0, EXP=1, RSQRT=2

    input  logic [ELEM_W-1:0] x_data,
    input  logic              x_valid,
    output logic              x_ready,

    output logic [ELEM_W-1:0] y_data,
    output logic              y_valid,
    input  logic              y_ready
);

    // clk/rst_n are carried by the interface (pwl_unit clocks off y_if.clk)
    handshake_if #(.DATA_WIDTH(ELEM_W)) x_if (.clk(clk), .rst_n(rst_n));
    handshake_if #(.DATA_WIDTH(ELEM_W)) y_if (.clk(clk), .rst_n(rst_n));

    // test drives the x (input) channel
    assign x_if.data  = x_data;
    assign x_if.valid = x_valid;
    assign x_ready    = x_if.ready;

    // test reads the y (output) channel
    assign y_data     = y_if.data;
    assign y_valid    = y_if.valid;
    assign y_if.ready = y_ready;

    // the Makefile's `pwl` target copies the .hex tables into the sim run dir,
    // so $readmemh resolves them by bare filename
    pwl_unit #(
        .GELU_FILE ("gelu.hex"),
        .EXP_FILE  ("exp.hex"),
        .RSQRT_FILE("rsqrt.hex")
    ) dut (
        .fn_sel (nlin_fns_e'(fn_sel)),
        .x_if   (x_if.consumer),
        .y_if   (y_if.producer)
    );

endmodule
