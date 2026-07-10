// =====================================================================
// File:        rtl/nvu/pwl_unit.sv
// Owner:       zsaghir
// Purpose:     PWL approx: priority-encoder lookup + interpolate
// Depends on:  sim/pwl.py tables, npe_pkg.sv
// Integration: inside vcu.sv
// Tested by:   verif/unit/test_pwl_unit.py
// Tools:       verilator, cocotb, gtkwave
// =====================================================================

// =====================================================================
// File:        rtl/nvu/pwl_unit.sv
// Owner:       zsaghir
// Purpose:     PWL approx: priority-encoder lookup + interpolate
// Depends on:  sim/pwl.py tables, npe_pkg.sv
// Integration: inside vcu.sv
// Tested by:   verif/unit/test_pwl_unit.py
// Tools:       verilator, cocotb, gtkwave
// =====================================================================

import npe_pkg::*;

module pwl_unit # (
  parameter GELU_FILE = "gelu.hex",
  parameter EXP_FILE = "exp.hex",
  parameter RSQRT_FILE = "rsqrt.hex"
)(  
  // Input from MPC
  input nlin_fns_e fn_sel, // MPC sends which function the unit is approximating for
  
  // Ready-Valid Handshake
  handshake_if.consumer x_if, // Input from VCU (16-bits)
  handshake_if.producer y_if  // Output to VCU (16-bits)
);
  
  /* Memory registers storing .hex files which store # segments, knot samples, nodal values, and segment slopes needed for
     function approximation. mem_pwl is the active memory being used for computation, chosen by fn_sel from MPC
  */
  logic [ELEM_W-1:0] mem_gelu  [PWL_MEM_DEPTH-1:0];
  logic [ELEM_W-1:0] mem_exp   [PWL_MEM_DEPTH-1:0];
  logic [ELEM_W-1:0] mem_rsqrt [PWL_MEM_DEPTH-1:0];
  logic [ELEM_W-1:0] mem_pwl   [PWL_MEM_DEPTH-1:0];
  
  // Read in .hex files
  initial begin
    $readmemh(GELU_FILE, mem_gelu);
    $readmemh(EXP_FILE, mem_exp);
    $readmemh(RSQRT_FILE, mem_rsqrt);
  end
  
  // Choose which memory to use
  always_comb begin
  
    case (fn_sel)
      PWL_GELU: mem_pwl = mem_gelu;
      PWL_EXP: mem_pwl = mem_exp;
      PWL_RSQRT: mem_pwl = mem_rsqrt;
    endcase
    
  end
  
  /* Parse correct information from memory based on following format
  ----------------------------------------------------------------------------------------------------------------------------
  Each word is 16-bits (XXXX) 1-33, 34-66, 67-98
  word 0: stores # segments
  word 1 -> (PWL_MAX_SEGMENTS+1): kx[0,...,PWL_MAX_SEGMENTS] -> Each word stores knot sample 'x'
  word (PWL_MAX_SEGMENTS+2) -> (2*PWL_MAX_SEGMENTS+2): kv[0,...,PWL_MAX_SEGMENTS] -> Each word stores nodal value at knot 'x'
  word (2*PWL_MAX_SEGMENTS+3) -> (3*PWL_MAX_SEGMENTS+2): slope[0,...,PWL_MAX_SEGMENTS-1] -> Each word stores calculated slope   between two segements
  ----------------------------------------------------------------------------------------------------------------------------
  */
  
  logic [ELEM_W-1:0] num_segs;
  logic [ELEM_W-1:0] kx [0:PWL_MAX_SEGMENTS];
  logic [ELEM_W-1:0] kv [0:PWL_MAX_SEGMENTS];
  logic [ELEM_W-1:0] slope [0:PWL_MAX_SEGMENTS]; // store extra word for width consistency
  
  always_comb begin
    num_segs = mem_pwl[0];
    for (int i = 0; i < PWL_MAX_SEGMENTS + 1; i++) begin
      kx[i]    = mem_pwl[1 + i];                      // 1-33
      kv[i]    = mem_pwl[2 + PWL_MAX_SEGMENTS + i];   // 34-66
      slope[i] = mem_pwl[3 + 2*PWL_MAX_SEGMENTS + i]; // 67-99
    end
  end
  
  // Boundaries are the same: VCU -> PWL and PWL -> VCU. So we pass through the ready signal from the VCU
  assign x_if.ready = y_if.ready;
  
  // Step 1: Clamp inputs to outer boundaries if necessary (if input is outside function range)
  logic [ELEM_W-1:0] x_clamped;
  
  always_comb begin
    if ($signed(x_if.data) < $signed(kx[0]))
      x_clamped = kx[0];
    else if ($signed(x_if.data) > $signed(kx[num_segs]))
      x_clamped = kx[num_segs];
    else
      x_clamped = x_if.data;
  end
  
  // Step 2: Priority Encoder - Identify the segment that the input belongs to
  
  logic [$clog2(PWL_MAX_SEGMENTS)-1:0] seg_idx;
  
  always_comb begin
    seg_idx = 0; // default
    for (int i = PWL_MAX_SEGMENTS-1; i >= 0; i--) begin
      if (i < num_segs && $signed(x_clamped) >= $signed(kx[i]))
        seg_idx = i;
    end
  end
  
  // Step 3: Compute approximation and saturate value (Algorithm 1)
  logic signed [ELEM_W*2-1:0] product, y_wide;
  logic signed [ELEM_W-1:0]   y_sat;

  always_comb begin
    product = ($signed(x_clamped) - $signed(kx[seg_idx])) * $signed(slope[seg_idx]);
    y_wide  = $signed(kv[seg_idx]) + (product >>> FRAC);
    if (y_wide > 32767)  
      y_sat = 32767;
    else if (y_wide < -32768) 
      y_sat = -32768;
    else
      y_sat = y_wide[ELEM_W-1:0];
  end
  
  // Step 4: Register outputs (1-cycle latency)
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

