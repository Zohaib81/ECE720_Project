// =====================================================================
// File:        testing/unit/tb_vcu.sv
// Owner:       guneet.matharu
// Purpose:     flat cocotb-friendly wrapper around rtl/nvu/vcu.sv
// Depends on:  rtl/common/npe_pkg.sv, rtl/common/handshake_if.sv,
//              rtl/nvu/{vcu_alu,vcu_mult,vcu_shift,vcu_reduce,vcu_permute,vcu}.sv
// Integration: TOPLEVEL for the VCU requantize unit test
// Tested by:   testing/unit/test_vcu_requant.py
// Tools:       verilator, cocotb
// =====================================================================
//
// vcu exposes its PWL port through SystemVerilog interfaces (handshake_if),
// which cocotb/Verilator cannot drive or read into. This wrapper instantiates
// them internally and re-exposes only the flat ports the test needs.
//
// The PWL channel is TIED OFF, not exercised: this wrapper exists to reach the
// VMUL requantize path (vcu.sv result-selection stage), which is the only place
// the >>imm rounding convention is applied. pwl_unit itself is covered
// separately by tb_pwl / test_pwl_unit.
//   x channel: vcu is the producer -> the wrapper supplies ready
//   y channel: vcu is the consumer and drives ready itself -> the wrapper
//              supplies data/valid only (never ready, or it would be a conflict)
//
module tb_vcu
    import npe_pkg::*;
#(
    parameter int W     = 16,
    parameter int LANES = 8
)(
    input  logic clk,
    input  logic rst_n,

    input  logic             in_valid,
    input  logic [3:0]       vcu_op,
    input  logic [5:0]       imm,            // requantize shift amount
    input  logic             src0_is_scalar,
    input  logic             src1_is_scalar, // 1 = VSMUL (vector x scalar)
    input  logic             dst_is_scalar,
    input  logic [LANES-1:0] lane_mask,

    input  logic signed [W-1:0]      vs0_data [LANES],
    input  logic signed [W-1:0]      vs1_data [LANES],
    input  logic signed [SREG_W-1:0] scalar0_data,
    input  logic signed [SREG_W-1:0] scalar1_data,

    output logic signed [W-1:0]      vd_data [LANES],
    output logic                     vd_valid,
    output logic signed [SREG_W-1:0] srf_wdata,
    output logic                     srf_we
);

    localparam int PWL_DW = LANES * W;

    handshake_if #(.DATA_WIDTH(PWL_DW)) pwl_x (.clk(clk), .rst_n(rst_n));
    handshake_if #(.DATA_WIDTH(PWL_DW)) pwl_y (.clk(clk), .rst_n(rst_n));

    // Stand in for the PWL block: always accept requests, never return results.
    // VNONLINEAR is not driven by this test, so no transaction ever starts.
    assign pwl_x.ready = 1'b1;
    assign pwl_y.data  = '0;
    assign pwl_y.valid = 1'b0;

    vcu #(.W(W), .LANES(LANES)) dut (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .vcu_op(vcu_op), .imm(imm),
        .src0_is_scalar(src0_is_scalar),
        .src1_is_scalar(src1_is_scalar),
        .dst_is_scalar(dst_is_scalar),
        .lane_mask(lane_mask),
        .vs0_data(vs0_data), .vs1_data(vs1_data),
        .scalar0_data(scalar0_data), .scalar1_data(scalar1_data),
        .vd_data(vd_data), .vd_valid(vd_valid),
        .srf_wdata(srf_wdata), .srf_we(srf_we),
        .pwl_x_if(pwl_x.producer),
        .pwl_y_if(pwl_y.consumer)
    );

endmodule
