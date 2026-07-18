// =====================================================================
// File:        rtl/nvu/pwl_unit.sv
// Owner:       zsaghir
// Purpose:     registered non-uniform PWL lookup/interpolation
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

  localparam int SEG_IDX_W = (PWL_MAX_SEGMENTS <= 1)
                         ? 1 : $clog2(PWL_MAX_SEGMENTS);
  localparam int DELTA_W   = ELEM_W + 1;
  localparam int PROD_W    = DELTA_W + ELEM_W;
  localparam int Y_W       = PROD_W + 1;

  // Frozen 97-word table layout for PWL_MAX_SEGMENTS=32:
  //   [0]       active entry count
  //   [1:32]    kx[0:31]
  //   [33:64]   kv[0:31]
  //   [65:96]   slope[0:31]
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

  // Table word 0 is the highest active segment index, not a count.
  logic [ELEM_W-1:0] nseg_raw;
  logic [SEG_IDX_W-1:0] nseg;
  logic signed [ELEM_W-1:0] kx    [0:PWL_MAX_SEGMENTS-1];
  logic signed [ELEM_W-1:0] kv    [0:PWL_MAX_SEGMENTS-1];
  logic signed [ELEM_W-1:0] slope [0:PWL_MAX_SEGMENTS-1];

  always_comb begin
    nseg_raw = mem_pwl[0];

    // Valid table indices are 0..PWL_MAX_SEGMENTS-1. The final active
    // index nseg is inclusive and normally contains the zero-slope
    // upper-clamp segment.
    if ($unsigned(nseg_raw) >= PWL_MAX_SEGMENTS)
      nseg = SEG_IDX_W'(PWL_MAX_SEGMENTS - 1);
    else
      nseg = nseg_raw[SEG_IDX_W-1:0];

    for (int i = 0; i < PWL_MAX_SEGMENTS; i++) begin
      kx[i]    = $signed(mem_pwl[1 + i]);
      kv[i]    = $signed(mem_pwl[1 + PWL_MAX_SEGMENTS + i]);
      slope[i] = $signed(mem_pwl[1 + 2*PWL_MAX_SEGMENTS + i]);
    end
  end

  // A 97-word table stores one start point/value/slope per segment.
  // Values below the first segment are clamped to the first start point.
  // Values above the last start point continue through the final segment.
  logic signed [ELEM_W-1:0] x_eval;

  always_comb begin
    if ($signed(x_if.data) < kx[0])
      x_eval = kx[0];
    else
      x_eval = $signed(x_if.data);
  end

  // Select the highest valid segment in the inclusive range 0..nseg
  // whose start point is <= x. Padding entries above nseg are ignored.
  logic [SEG_IDX_W-1:0] seg_idx;
  logic found;

  always_comb begin
    seg_idx = '0;
    found   = 1'b0;

    for (int i = PWL_MAX_SEGMENTS-1; i >= 0; i--) begin
      if (!found &&
          (i <= int'($unsigned(nseg))) &&
          (x_eval >= kx[i])) begin
        seg_idx = SEG_IDX_W'(i);
        found   = 1'b1;
      end
    end
  end

  // Widen before subtraction and multiplication. Without this, the
  // 16-bit subtraction can wrap before the product is formed.
  logic signed [DELTA_W-1:0] delta;
  logic signed [PROD_W-1:0]  product;
  logic signed [PROD_W-1:0]  scaled_product;
  logic signed [Y_W-1:0]     kv_ext;
  logic signed [Y_W-1:0]     scaled_ext;
  logic signed [Y_W-1:0]     y_wide;
  logic signed [Y_W-1:0]     y_max_ext;
  logic signed [Y_W-1:0]     y_min_ext;
  logic signed [ELEM_W-1:0]  y_sat;

  always_comb begin
    delta = $signed({x_eval[ELEM_W-1], x_eval})
          - $signed({kx[seg_idx][ELEM_W-1], kx[seg_idx]});

    product = delta * slope[seg_idx];
    scaled_product = product >>> FRAC;

    kv_ext = {{(Y_W-ELEM_W){kv[seg_idx][ELEM_W-1]}}, kv[seg_idx]};
    scaled_ext = {{(Y_W-PROD_W){scaled_product[PROD_W-1]}},
                  scaled_product};
    y_wide = kv_ext + scaled_ext;

    y_max_ext = Y_W'((1 <<< (ELEM_W-1)) - 1);
    y_min_ext = -Y_W'(1 <<< (ELEM_W-1));

    if (y_wide > y_max_ext)
      y_sat = {1'b0, {(ELEM_W-1){1'b1}}};
    else if (y_wide < y_min_ext)
      y_sat = {1'b1, {(ELEM_W-1){1'b0}}};
    else
      y_sat = y_wide[ELEM_W-1:0];
  end

  // One-entry registered ready/valid output. This preserves the fix for
  // the GELU deadlock by returning the PWL result one cycle after accept.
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
