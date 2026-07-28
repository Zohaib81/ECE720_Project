// =====================================================================
// File:        rtl/nvu/vcu.sv
// Owner:       zsaghir
// Purpose:     Vector Compute Unit integrating the existing ALU,
//              multiplier, shifter, reduction, permutation, and PWL units.
// =====================================================================
module vcu
  import npe_pkg::*;
#(
  parameter int W     = MMEM_WIDTH,
  parameter int LANES = VRWIDTH / W,
  parameter int OW    = W + $clog2(LANES),
  parameter int OUT_W = 2 * W,
  parameter string GELU_FILE  = "gelu.hex",
  parameter string EXP_FILE   = "exp.hex",
  parameter string RSQRT_FILE = "rsqrt.hex"
)(
  input  logic clk,
  input  logic rst_n,

  input  logic        in_valid,
  input  logic [3:0]  vcu_op,
  input  logic [5:0]  imm,
  input  logic        src0_is_scalar,
  input  logic        src1_is_scalar,
  input  logic        dst_is_scalar,
  input  logic [LANES-1:0] lane_mask,

  input  logic signed [W-1:0]      vs0_data [LANES],
  input  logic signed [W-1:0]      vs1_data [LANES],
  input  logic signed [SREG_W-1:0] scalar0_data,
  input  logic signed [SREG_W-1:0] scalar1_data,

  output logic signed [W-1:0]      vd_data [LANES],
  output logic                     vd_valid,
  output logic signed [SREG_W-1:0] srf_wdata,
  output logic                     srf_we,

  handshake_if.producer pwl_x_if,
  handshake_if.consumer pwl_y_if
);

  // ------------------------------------------------------------------
  // Scalar broadcast and lane masking
  // ------------------------------------------------------------------
  function automatic logic signed [W-1:0] scalar_to_lane(
      input logic signed [SREG_W-1:0] value
  );
    logic signed [SREG_W-1:0] max_value;
    logic signed [SREG_W-1:0] min_value;
    begin
      max_value = (SREG_W'(1) <<< (W-1)) - 1;
      min_value = -(SREG_W'(1) <<< (W-1));
      if (value > max_value)
        scalar_to_lane = {1'b0, {(W-1){1'b1}}};
      else if (value < min_value)
        scalar_to_lane = {1'b1, {(W-1){1'b0}}};
      else
        scalar_to_lane = value[W-1:0];
    end
  endfunction

  localparam int SCALAR_MUL_W = W + SREG_W;

  function automatic logic signed [W-1:0] sat_mult(
      input logic signed [SCALAR_MUL_W-1:0] value
  );
    logic signed [SCALAR_MUL_W-1:0] max_value;
    logic signed [SCALAR_MUL_W-1:0] min_value;
    begin
      max_value = (SCALAR_MUL_W'(1) <<< (W-1)) - 1;
      min_value = -(SCALAR_MUL_W'(1) <<< (W-1));
      if (value > max_value)
        sat_mult = {1'b0, {(W-1){1'b1}}};
      else if (value < min_value)
        sat_mult = {1'b1, {(W-1){1'b0}}};
      else
        sat_mult = value[W-1:0];
    end
  endfunction

  function automatic logic signed [W-1:0] sat_lane_wide(
      input logic signed [W:0] value
  );
    logic signed [W:0] max_value;
    logic signed [W:0] min_value;
    begin
      max_value = {2'b00, {(W-1){1'b1}}};
      min_value = {2'b11, {(W-1){1'b0}}};
      if (value > max_value)
        sat_lane_wide = {1'b0, {(W-1){1'b1}}};
      else if (value < min_value)
        sat_lane_wide = {1'b1, {(W-1){1'b0}}};
      else
        sat_lane_wide = value[W-1:0];
    end
  endfunction

  logic signed [W-1:0] a_lanes [LANES];
  logic signed [W-1:0] b_lanes [LANES];
  logic signed [W-1:0] reduce_lanes [LANES];

  always_comb begin
    for (int i = 0; i < LANES; i++) begin
      a_lanes[i] = src0_is_scalar ? scalar_to_lane(scalar0_data)
                                  : vs0_data[i];
      b_lanes[i] = src1_is_scalar ? scalar_to_lane(scalar1_data)
                                  : vs1_data[i];

      if (lane_mask[i])
        reduce_lanes[i] = a_lanes[i];
      else if (vcu_op == VCU_VREDMAX)
        reduce_lanes[i] = {1'b1, {(W-1){1'b0}}};
      else
        reduce_lanes[i] = '0;
    end
  end

  // ------------------------------------------------------------------
  // Existing VCU functional-unit instances
  // ------------------------------------------------------------------
  logic alu_valid, mult_valid, shift_valid, reduce_valid, permute_valid;
  logic [2:0] alu_op;

  always_comb begin
    alu_valid = in_valid && (vcu_op inside {
      VCU_VADD, VCU_VSUB, VCU_VMIN, VCU_VMAX, VCU_VCMP
    });
    mult_valid    = in_valid && (vcu_op == VCU_VMUL) && !src1_is_scalar;
    shift_valid   = in_valid && (vcu_op == VCU_VSHIFT);
    reduce_valid  = in_valid && (vcu_op inside {VCU_VREDSUM, VCU_VREDMAX});
    permute_valid = in_valid && (vcu_op == VCU_VPERMUTE);

    unique case (vcu_op)
      VCU_VADD: alu_op = 3'd0;
      VCU_VSUB: alu_op = 3'd1;
      VCU_VMIN: alu_op = 3'd2;
      VCU_VMAX: alu_op = 3'd3;
      VCU_VCMP: alu_op = 3'd5;
      default:  alu_op = 3'd0;
    endcase
  end

  logic signed [W-1:0] alu_y [LANES];
  logic alu_out_valid;

  vcu_alu #(.W(W), .LANES(LANES)) u_alu (
    .clk(clk), .rst_n(rst_n),
    .in_valid(alu_valid), .op(alu_op),
    .a(a_lanes), .b(b_lanes),
    .y(alu_y), .out_valid(alu_out_valid)
  );

  logic signed [OUT_W-1:0] mult_y [LANES];
  logic mult_out_valid;

  vcu_mult #(.W(W), .LANES(LANES), .OUT_W(OUT_W)) u_mult (
    .clk(clk), .rst_n(rst_n),
    .in_valid(mult_valid), .a(a_lanes), .b(b_lanes),
    .y(mult_y), .out_valid(mult_out_valid)
  );

  logic signed [W-1:0] shift_y [LANES];
  logic shift_out_valid;

  vcu_shift #(.W(W), .LANES(LANES)) u_shift (
    .clk(clk), .rst_n(rst_n),
    .in_valid(shift_valid), .op(1'b1),
    .shamt(imm[$clog2(W)-1:0]),
    .vin(a_lanes), .y(shift_y), .out_valid(shift_out_valid)
  );

  logic signed [OW-1:0] reduce_out;
  logic reduce_out_valid;

  vcu_reduce #(.W(W), .LANES(LANES), .OW(OW)) u_reduce (
    .clk(clk), .rst_n(rst_n),
    .in_valid(reduce_valid),
    .op(vcu_op == VCU_VREDMAX),
    .vin(reduce_lanes),
    .out(reduce_out), .out_valid(reduce_out_valid)
  );

  logic signed [W-1:0] permute_y [LANES];
  logic permute_out_valid;

  vcu_permute #(.W(W), .LANES(LANES)) u_permute (
    .clk(clk), .rst_n(rst_n),
    .in_valid(permute_valid),
    .op(imm[1:0]),
    .amt(imm[$clog2(LANES)-1:0]),
    .a(a_lanes), .y(permute_y), .out_valid(permute_out_valid)
  );

  // The PWL units are instantiated in nvu_top, one per vector lane.
  // Pack lane i into bits [i*W +: W], matching all memory/VRF views.
  // Streaming concatenation reverses this mapping on some tools.
  always_comb begin
    pwl_x_if.data = '0;
    for (int i = 0; i < LANES; i++)
      pwl_x_if.data[i*W +: W] = a_lanes[i];
  end
  assign pwl_x_if.valid = in_valid && (vcu_op == VCU_VNONLINEAR);
  assign pwl_y_if.ready = 1'b1;

  // ------------------------------------------------------------------
  // One-cycle control alignment with the registered functional units
  // ------------------------------------------------------------------
  logic [3:0] op_q;
  logic [5:0] imm_q;
  logic src1_is_scalar_q;
  logic dst_is_scalar_q;
  logic [LANES-1:0] lane_mask_q;
  logic signed [W-1:0] cmp_ge_q [LANES];
  logic signed [W:0] add_wide_q [LANES];
  logic signed [W:0] sub_wide_q [LANES];
  logic signed [SCALAR_MUL_W-1:0] scalar_mult_q [LANES];
  logic scalar_mult_valid_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      op_q            <= VCU_NOP;
      imm_q           <= '0;
      src1_is_scalar_q <= 1'b0;
      dst_is_scalar_q  <= 1'b0;
      lane_mask_q      <= '0;
      scalar_mult_valid_q <= 1'b0;
      for (int i = 0; i < LANES; i++) begin
        cmp_ge_q[i]      <= '0;
        add_wide_q[i]    <= '0;
        sub_wide_q[i]    <= '0;
        scalar_mult_q[i] <= '0;
      end
    end else begin
      scalar_mult_valid_q <= in_valid && (vcu_op == VCU_VMUL)
                            && src1_is_scalar;
      if (in_valid) begin
        op_q               <= vcu_op;
        imm_q              <= imm;
        src1_is_scalar_q   <= src1_is_scalar;
        dst_is_scalar_q    <= dst_is_scalar;
        lane_mask_q        <= lane_mask;
        for (int i = 0; i < LANES; i++) begin
          cmp_ge_q[i] <= ($signed(a_lanes[i]) >= $signed(b_lanes[i]))
                         ? W'(1) : '0;
          add_wide_q[i] <= $signed({a_lanes[i][W-1], a_lanes[i]})
                         + $signed({b_lanes[i][W-1], b_lanes[i]});
          sub_wide_q[i] <= $signed({a_lanes[i][W-1], a_lanes[i]})
                         - $signed({b_lanes[i][W-1], b_lanes[i]});
          if ((vcu_op == VCU_VMUL) && src1_is_scalar)
            scalar_mult_q[i] <= $signed(a_lanes[i]) * $signed(scalar1_data);
        end
      end
    end
  end

  // ------------------------------------------------------------------
  // Result selection
  // ------------------------------------------------------------------
  logic signed [SCALAR_MUL_W-1:0] mult_full [LANES];
  logic signed [SCALAR_MUL_W-1:0] mult_shifted [LANES];
  logic signed [SCALAR_MUL_W-1:0] round_bias;

  always_comb begin
    if (imm_q == 0)
      round_bias = '0;
    else
      round_bias = SCALAR_MUL_W'(1) <<< (imm_q - 1'b1);

    for (int i = 0; i < LANES; i++) begin
      if (src1_is_scalar_q)
        mult_full[i] = scalar_mult_q[i];
      else
        mult_full[i] = {{(SCALAR_MUL_W-OUT_W){mult_y[i][OUT_W-1]}},
                        mult_y[i]};

      if (imm_q == 0)
        mult_shifted[i] = mult_full[i];
      else
        // Match nvu_model._rq(): (product + 2^(sh-1)) >>> sh.
        mult_shifted[i] = (mult_full[i] + round_bias) >>> imm_q;
    end
  end

  always_comb begin
    vd_data   = '{default:'0};
    vd_valid  = 1'b0;
    srf_wdata = '0;
    srf_we    = 1'b0;

    unique case (op_q)
      VCU_VADD: begin
        vd_valid = alu_out_valid && !dst_is_scalar_q;
        for (int i = 0; i < LANES; i++)
          if (lane_mask_q[i]) vd_data[i] = sat_lane_wide(add_wide_q[i]);
      end

      VCU_VSUB: begin
        vd_valid = alu_out_valid && !dst_is_scalar_q;
        for (int i = 0; i < LANES; i++)
          if (lane_mask_q[i]) vd_data[i] = sat_lane_wide(sub_wide_q[i]);
      end

      VCU_VMIN, VCU_VMAX: begin
        vd_valid = alu_out_valid && !dst_is_scalar_q;
        for (int i = 0; i < LANES; i++)
          if (lane_mask_q[i]) vd_data[i] = alu_y[i];
      end

      VCU_VCMP: begin
        vd_valid = alu_out_valid && !dst_is_scalar_q;
        for (int i = 0; i < LANES; i++)
          if (lane_mask_q[i]) vd_data[i] = cmp_ge_q[i];
      end

      VCU_VMUL: begin
        vd_valid = (src1_is_scalar_q ? scalar_mult_valid_q : mult_out_valid)
                   && !dst_is_scalar_q;
        for (int i = 0; i < LANES; i++)
          if (lane_mask_q[i]) vd_data[i] = sat_mult(mult_shifted[i]);
      end

      VCU_VSHIFT: begin
        vd_valid = shift_out_valid && !dst_is_scalar_q;
        for (int i = 0; i < LANES; i++)
          if (lane_mask_q[i]) vd_data[i] = shift_y[i];
      end

      VCU_VREDSUM, VCU_VREDMAX: begin
        srf_wdata = {{(SREG_W-OW){reduce_out[OW-1]}}, reduce_out};
        srf_we    = reduce_out_valid;
      end

      VCU_VPERMUTE: begin
        vd_valid = permute_out_valid && !dst_is_scalar_q;
        for (int i = 0; i < LANES; i++)
          if (lane_mask_q[i]) vd_data[i] = permute_y[i];
      end

      VCU_VNONLINEAR: begin
        if (dst_is_scalar_q) begin
          srf_wdata = {{(SREG_W-W){pwl_y_if.data[W-1]}},
                       pwl_y_if.data[W-1:0]};
          srf_we = pwl_y_if.valid;
        end else begin
          vd_valid = pwl_y_if.valid;
          for (int i = 0; i < LANES; i++) begin
            if (lane_mask_q[i])
              vd_data[i] = pwl_y_if.data[i*W +: W];
          end
        end
      end

      default: begin
        vd_valid = 1'b0;
        srf_we   = 1'b0;
      end
    endcase
  end

endmodule
