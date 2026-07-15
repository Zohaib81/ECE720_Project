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

  // A table holds PWL_MAX_SEGMENTS entries indexed 0..PWL_MAX_SEGMENTS-1.
  // The count needs to represent PWL_MAX_SEGMENTS itself, while an index does not.
  localparam int PWL_SEG_IDX_W = (PWL_MAX_SEGMENTS <= 1)
                               ? 1 : $clog2(PWL_MAX_SEGMENTS);
  localparam logic [ELEM_W-1:0] PWL_MAX_SEGMENTS_ELEM =
      ELEM_W'(PWL_MAX_SEGMENTS);

  // Frozen table layout (97 words when PWL_MAX_SEGMENTS=32):
  //   [0]                         number of valid table entries
  //   [1 .. N]                    kx[0 .. N-1]
  //   [1+N .. 1+2N-1]            kv[0 .. N-1]
  //   [1+2N .. 1+3N-1]           slope[0 .. N-1]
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

  logic [ELEM_W-1:0] num_entries_raw;
  logic [$clog2(PWL_MAX_SEGMENTS+1)-1:0] num_entries;
  logic signed [ELEM_W-1:0] kx    [0:PWL_MAX_SEGMENTS-1];
  logic signed [ELEM_W-1:0] kv    [0:PWL_MAX_SEGMENTS-1];
  logic signed [ELEM_W-1:0] slope [0:PWL_MAX_SEGMENTS-1];

  always_comb begin
    num_entries_raw = mem_pwl[0];
    if ($unsigned(num_entries_raw) < 1)
      num_entries = 1;
    else if ($unsigned(num_entries_raw) > $unsigned(PWL_MAX_SEGMENTS_ELEM))
      num_entries = $clog2(PWL_MAX_SEGMENTS+1)'(PWL_MAX_SEGMENTS);
    else
      num_entries = num_entries_raw[$clog2(PWL_MAX_SEGMENTS+1)-1:0];

    for (int i = 0; i < PWL_MAX_SEGMENTS; i++) begin
      kx[i]    = $signed(mem_pwl[1 + i]);
      kv[i]    = $signed(mem_pwl[1 + PWL_MAX_SEGMENTS + i]);
      slope[i] = $signed(mem_pwl[1 + 2*PWL_MAX_SEGMENTS + i]);
    end
  end

  integer last_idx;
  logic signed [ELEM_W-1:0] x_clamped;

  always_comb begin
    last_idx = int'(num_entries) - 1;

    if ($signed(x_if.data) < kx[0])
      x_clamped = kx[0];
    else if ($signed(x_if.data) > kx[last_idx])
      x_clamped = kx[last_idx];
    else
      x_clamped = $signed(x_if.data);
  end

  logic [PWL_SEG_IDX_W-1:0] seg_idx;
  logic found;

  always_comb begin
    seg_idx = '0;
    found   = 1'b0;
    for (int i = PWL_MAX_SEGMENTS-1; i >= 0; i--) begin
      if (!found && (i < int'($unsigned(num_entries)))
          && (x_clamped >= kx[i])) begin
        seg_idx = PWL_SEG_IDX_W'(i);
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

  // One-cycle registered response aligns PWL completion with vcu.sv's
  // registered op_q while nvu_top is in BX_V*_WAIT.
  assign x_if.ready = y_if.ready;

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
