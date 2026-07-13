// =====================================================================
// File:        rtl/nvu/pwl_unit.sv
// Owner:       zsaghir
// Purpose:     combinational non-uniform PWL lookup/interpolation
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

  logic [ELEM_W-1:0] mem_gelu  [0:PWL_MEM_DEPTH-1];
  logic [ELEM_W-1:0] mem_exp   [0:PWL_MEM_DEPTH-1];
  logic [ELEM_W-1:0] mem_rsqrt [0:PWL_MEM_DEPTH-1];
  logic [ELEM_W-1:0] mem_pwl   [0:PWL_MEM_DEPTH-1];

  integer init_i;
  integer table_fd;
  initial begin
    for (init_i = 0; init_i < PWL_MEM_DEPTH; init_i = init_i + 1) begin
      mem_gelu[init_i]  = '0;
      mem_exp[init_i]   = '0;
      mem_rsqrt[init_i] = '0;
    end
    
      $readmemh(GELU_FILE, mem_gelu);
      $readmemh(EXP_FILE, mem_exp);
      $readmemh(RSQRT_FILE, mem_rsqrt);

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

  logic [ELEM_W-1:0] num_segs;
  logic signed [ELEM_W-1:0] kx    [0:PWL_MAX_SEGMENTS];
  logic signed [ELEM_W-1:0] kv    [0:PWL_MAX_SEGMENTS];
  logic signed [ELEM_W-1:0] slope [0:PWL_MAX_SEGMENTS];

  always_comb begin
    num_segs = mem_pwl[0];
    for (int i = 0; i <= PWL_MAX_SEGMENTS; i++) begin
      kx[i] = $signed(mem_pwl[1 + i]);
      kv[i] = $signed(mem_pwl[2 + PWL_MAX_SEGMENTS + i]);
      if (i < PWL_MAX_SEGMENTS)
        slope[i] = $signed(mem_pwl[3 + 2*PWL_MAX_SEGMENTS + i]);
      else
        slope[i] = '0;
    end
  end

  logic signed [ELEM_W-1:0] x_clamped;
  integer last_knot;

  always_comb begin
    last_knot = int'(num_segs);
    if (last_knot < 1)
      last_knot = 1;
    else if (last_knot > PWL_MAX_SEGMENTS)
      last_knot = PWL_MAX_SEGMENTS;

    if ($signed(x_if.data) < kx[0])
      x_clamped = kx[0];
    else if ($signed(x_if.data) > kx[last_knot])
      x_clamped = kx[last_knot];
    else
      x_clamped = $signed(x_if.data);
  end

  logic [$clog2(PWL_MAX_SEGMENTS)-1:0] seg_idx;
  logic found;

  // Algorithm 2 from the paper: scan from the highest segment down and
  // retain the first match. The old implementation kept overwriting the
  // result and therefore frequently selected segment zero.
  always_comb begin
    seg_idx = '0;
    found   = 1'b0;
    for (int i = PWL_MAX_SEGMENTS-1; i >= 0; i--) begin
      if (!found && (i < last_knot) && (x_clamped >= kx[i])) begin
        seg_idx = i;
        found   = 1'b1;
      end
    end
  end

  logic signed [(2*ELEM_W)-1:0] product;
  logic signed [(2*ELEM_W)-1:0] y_wide;
  logic signed [ELEM_W-1:0] y_sat;

  always_comb begin
    product = (x_clamped - kx[seg_idx]) * slope[seg_idx];
    y_wide  = {{ELEM_W{kv[seg_idx][ELEM_W-1]}}, kv[seg_idx]}
              + (product >>> FRAC);

    if (y_wide > $signed({1'b0, {(ELEM_W-1){1'b1}}}))
      y_sat = {1'b0, {(ELEM_W-1){1'b1}}};
    else if (y_wide < $signed({1'b1, {(ELEM_W-1){1'b0}}}))
      y_sat = {1'b1, {(ELEM_W-1){1'b0}}};
    else
      y_sat = y_wide[ELEM_W-1:0];
  end

  // Combinational ready/valid behavior allows dependent VCU slots in one
  // VLIW bundle to be chained by nvu_top.
  assign x_if.ready = y_if.ready;
  assign y_if.valid = x_if.valid;
  assign y_if.data  = y_sat;

endmodule
