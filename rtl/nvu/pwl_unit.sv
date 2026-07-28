// =====================================================================
// File:        rtl/nvu/pwl_unit.sv
// Owner:       zsaghir
// Purpose:     registered non-uniform PWL lookup/interpolation
// Depends on:  pwl_fixed.py table format, npe_pkg.sv, handshake_if.sv
// =====================================================================

import npe_pkg::*;

module pwl_unit #(
  parameter string GELU_FILE  = "gelu.hex",
  parameter string EXP_FILE   = "exp.hex",
  parameter string RSQRT_FILE = "rsqrt.hex"
)(
  input nlin_fns_e fn_sel,
  handshake_if.consumer x_if,
  handshake_if.producer y_if
);

  localparam int SEG_IDX_W = (PWL_MAX_SEGMENTS <= 2)
                         ? 1 : $clog2(PWL_MAX_SEGMENTS-1);
  localparam int SEG_CNT_W = $clog2(PWL_MAX_SEGMENTS);
  localparam int DELTA_W   = ELEM_W + 1;
  localparam int PROD_W    = DELTA_W + ELEM_W;
  localparam int Y_W       = PROD_W + 1;

  // Frozen 97-word table layout for PWL_MAX_SEGMENTS=32:
  //   [0]       nseg (number of active line segments)
  //   [1:32]    kx[0:31]    -- nseg+1 active knots
  //   [33:64]   kv[0:31]    -- nseg+1 active nodal values
  //   [65:96]   slope[0:31] -- slopes 0..nseg-1; remainder is padding
  logic [ELEM_W-1:0] mem_gelu  [0:PWL_MEM_DEPTH-1];
  logic [ELEM_W-1:0] mem_exp   [0:PWL_MEM_DEPTH-1];
  logic [ELEM_W-1:0] mem_rsqrt [0:PWL_MEM_DEPTH-1];
  logic [ELEM_W-1:0] mem_pwl   [0:PWL_MEM_DEPTH-1];

  integer init_i;
  initial begin
    for (init_i = 0; init_i < PWL_MEM_DEPTH; init_i = init_i + 1) begin
      mem_gelu[init_i]  = '0;
      mem_exp[init_i]   = '0;
      mem_rsqrt[init_i] = '0;
    end
    if (GELU_FILE  != "") $readmemh(GELU_FILE,  mem_gelu);
    if (EXP_FILE   != "") $readmemh(EXP_FILE,   mem_exp);
    if (RSQRT_FILE != "") $readmemh(RSQRT_FILE, mem_rsqrt);
  end

  always_comb begin
    for (int i = 0; i < PWL_MEM_DEPTH; i++) begin
      unique case (fn_sel)
        PWL_GELU:  mem_pwl[i] = mem_gelu[i];
        PWL_EXP:   mem_pwl[i] = mem_exp[i];
        PWL_RSQRT: mem_pwl[i] = mem_rsqrt[i];
        default:   mem_pwl[i] = '0;
      endcase
    end
  end

  logic [ELEM_W-1:0] nseg_raw;
  logic [SEG_CNT_W-1:0] nseg;
  logic signed [ELEM_W-1:0] kx    [0:PWL_MAX_SEGMENTS-1];
  logic signed [ELEM_W-1:0] kv    [0:PWL_MAX_SEGMENTS-1];
  logic signed [ELEM_W-1:0] slope [0:PWL_MAX_SEGMENTS-1];

  always_comb begin
    nseg_raw = mem_pwl[0];
    if ($unsigned(nseg_raw) < 1)
      nseg = SEG_CNT_W'(1);
    else if ($unsigned(nseg_raw) >= PWL_MAX_SEGMENTS)
      nseg = SEG_CNT_W'(PWL_MAX_SEGMENTS-1);
    else
      nseg = nseg_raw[SEG_CNT_W-1:0];

    for (int i = 0; i < PWL_MAX_SEGMENTS; i++) begin
      kx[i]    = $signed(mem_pwl[1 + i]);
      kv[i]    = $signed(mem_pwl[1 + PWL_MAX_SEGMENTS + i]);
      slope[i] = $signed(mem_pwl[1 + 2*PWL_MAX_SEGMENTS + i]);
    end
  end

  // Match sw/sim/pwl_fixed.py exactly:
  //   1) clamp x into [kx[0], kx[nseg]]
  //   2) choose the largest segment i<nseg with x>=kx[i]
  //   3) interpolate, except return kv[nseg] exactly at the upper clamp
  logic signed [ELEM_W-1:0] x_clamped;
  always_comb begin
    if ($signed(x_if.data) < kx[0])
      x_clamped = kx[0];
    else if ($signed(x_if.data) > kx[nseg])
      x_clamped = kx[nseg];
    else
      x_clamped = $signed(x_if.data);
  end

  logic [SEG_IDX_W-1:0] seg_idx;
  logic found;
  always_comb begin
    seg_idx = '0;
    found   = 1'b0;
    for (int i = PWL_MAX_SEGMENTS-2; i >= 0; i--) begin
      if (!found && (i < int'($unsigned(nseg))) && (x_clamped >= kx[i])) begin
        seg_idx = SEG_IDX_W'(i);
        found   = 1'b1;
      end
    end
  end

  logic signed [DELTA_W-1:0] delta;
  logic signed [PROD_W-1:0] product;
  logic signed [PROD_W-1:0] scaled_product;
  logic signed [Y_W-1:0] kv_ext, scaled_ext, y_wide;
  logic signed [Y_W-1:0] y_max_ext, y_min_ext;
  logic signed [ELEM_W-1:0] y_sat;

  always_comb begin
    delta = $signed({x_clamped[ELEM_W-1], x_clamped})
          - $signed({kx[seg_idx][ELEM_W-1], kx[seg_idx]});
    product        = delta * slope[seg_idx];
    scaled_product = product >>> FRAC;

    kv_ext     = {{(Y_W-ELEM_W){kv[seg_idx][ELEM_W-1]}}, kv[seg_idx]};
    scaled_ext = {{(Y_W-PROD_W){scaled_product[PROD_W-1]}}, scaled_product};
    y_wide     = kv_ext + scaled_ext;

    // The software golden returns the final nodal value exactly at/above
    // the last knot rather than extrapolating the final interior segment.
    if (x_clamped >= kx[nseg])
      y_wide = {{(Y_W-ELEM_W){kv[nseg][ELEM_W-1]}}, kv[nseg]};

    y_max_ext = {{(Y_W-ELEM_W){1'b0}}, 1'b0, {(ELEM_W-1){1'b1}}};
    y_min_ext = {{(Y_W-ELEM_W){1'b1}}, 1'b1, {(ELEM_W-1){1'b0}}};

    if (y_wide > y_max_ext)
      y_sat = {1'b0, {(ELEM_W-1){1'b1}}};
    else if (y_wide < y_min_ext)
      y_sat = {1'b1, {(ELEM_W-1){1'b0}}};
    else
      y_sat = y_wide[ELEM_W-1:0];
  end

  // One-entry elastic output register.
  assign x_if.ready = !y_if.valid || y_if.ready;

  always_ff @(posedge y_if.clk or negedge y_if.rst_n) begin
    if (!y_if.rst_n) begin
      y_if.valid <= 1'b0;
      y_if.data  <= '0;
    end else if (x_if.valid && x_if.ready) begin
      y_if.valid <= 1'b1;
      y_if.data  <= y_sat;
    end else if (y_if.ready) begin
      y_if.valid <= 1'b0;
    end
  end

endmodule
