// =====================================================================
// File:        rtl/common/npe_pkg.sv
// Owner:       zsaghir
// Purpose:     shared NPE parameters, ISA enums, and helper functions
// =====================================================================
package npe_pkg;

  // -------------------------------------------------------------------
  // Common data widths
  // -------------------------------------------------------------------
  localparam int ELEM_W = 16;
  localparam int ACC_W  = 48;

  // MMU
  localparam int NUM_PE_PAPER = 128;
  localparam int NUM_PE_SIM   = 16;
  // Used during simulation to test paper values or for faster sims
  `ifdef SIM
      localparam int NUM_PE = NUM_PE_SIM;
  `else
      localparam int NUM_PE = NUM_PE_PAPER;
  `endif
  
  localparam int MACS_PER_PE = 16;
  localparam int NUM_MULT    = NUM_PE * MACS_PER_PE;
  localparam int MMU_WIDTH   = 16;
  localparam int MMEM_WIDTH  = 16;

  // NVU
  localparam int VRWIDTH   = 512;
  localparam int LANES     = VRWIDTH / ELEM_W; // 32 x 16-bit elements
  localparam int NUM_VREGS = 32;
  localparam int ADDRWIDTH = $clog2(NUM_VREGS);
  localparam int NVU_DISPATCH = 5;

  // Scalar register file. The micro-op encoding has 4-bit scalar indices.
  localparam int SREG_W    = 64;
  localparam int NUM_SREGS = 16;

  // -------------------------------------------------------------------
  // Piecewise-linear approximation tables
  // -------------------------------------------------------------------
  localparam int PWL_MAX_SEGMENTS = 32;
  localparam int PWL_MEM_DEPTH    = 3 * PWL_MAX_SEGMENTS + 1; //97 words
  localparam int FRAC             = 8;

  // Smallest positive Q(FRAC) value used as the default layernorm epsilon.
  localparam logic signed [SREG_W-1:0] LN_EPS_Q = SREG_W'(1);

  typedef enum logic [1:0] {
    PWL_GELU  = 2'b00,
    PWL_EXP   = 2'b01,
    PWL_RSQRT = 2'b10
  } nlin_fns_e;

  // -------------------------------------------------------------------
  // BERT-Base workload constants
  // -------------------------------------------------------------------
  localparam int HIDDEN           = 768;
  localparam int HEADS            = 12;
  localparam int HEAD_DIM         = HIDDEN / HEADS;
  localparam int FFN_DIM          = 3072;
  localparam int NUM_LAYERS       = 12;
  localparam int SEQ_LEN          = 128;
  localparam int ATTN_SCALE_SHIFT = 3;

  // -------------------------------------------------------------------
  // Memory IDs and address widths
  // -------------------------------------------------------------------
  typedef enum logic [1:0] {
    MEM_EXT  = 2'b00,
    MEM_MIB  = 2'b01,
    MEM_MMEM = 2'b10,
    MEM_NMEM = 2'b11
  } mem_id_e;

  localparam int EXT_AW  = 24;
  localparam int MIB_AW  = 22;
  localparam int MMEM_AW = 19;
  localparam int NMEM_AW = 19;
  localparam int BUS_ELEMS = 8;

  // Microprogram memory depth in 32-bit words.
  localparam int PROG_DEPTH = 512;

  // -------------------------------------------------------------------
  // Data types
  // -------------------------------------------------------------------
  typedef enum logic [1:0] {
    DTYPE_INT8  = 2'b00,
    DTYPE_INT16 = 2'b01,
    DTYPE_INT32 = 2'b10,
    DTYPE_INT64 = 2'b11
  } dtype_e;

  function automatic int dtype_width(input dtype_e dt);
    case (dt)
      DTYPE_INT8:  return 8;
      DTYPE_INT16: return 16;
      DTYPE_INT32: return 32;
      DTYPE_INT64: return 64;
      default:     return 16;
    endcase
  endfunction

  // -------------------------------------------------------------------
  // ISA format
  // -------------------------------------------------------------------
  typedef enum logic [5:0] {
    OP_NOP       = 6'h00,
    OP_LOAD      = 6'h01,
    OP_STORE     = 6'h02,
    OP_MATMUL    = 6'h10,
    OP_GELU      = 6'h20,
    OP_SOFTMAX   = 6'h21,
    OP_LAYERNORM = 6'h22,
    OP_VADD      = 6'h23,
    OP_COPY      = 6'h24,
    OP_HALT      = 6'h3f
  } opcode_e;

  localparam int DIM_WIDTH   = 32;
  localparam int MEMID_WIDTH = 2;
  localparam int ADDR_WIDTH  = 30;
  localparam int FLAGS_WIDTH = 8;
  localparam int RSVD_WIDTH  = 16;

  typedef struct packed {
    logic [DIM_WIDTH-1:0]   imm;
    logic [DIM_WIDTH-1:0]   dim_K;
    logic [DIM_WIDTH-1:0]   dim_N;
    logic [DIM_WIDTH-1:0]   dim_M;
    mem_id_e                s1_mem;
    logic [ADDR_WIDTH-1:0]  s1_addr;
    mem_id_e                s0_mem;
    logic [ADDR_WIDTH-1:0]  s0_addr;
    mem_id_e                dst_mem;
    logic [ADDR_WIDTH-1:0]  dst_addr;
    opcode_e                opcode;
    dtype_e                 dtype;
    logic [FLAGS_WIDTH-1:0] flags;
    logic [RSVD_WIDTH-1:0]  rsvd;
  } instr_t;

  localparam int FLG_BIAS         = 0;
  localparam int FLG_TRANSPOSE    = 1;
  localparam int FLG_SCALE        = 2;
  localparam int FLG_ACC          = 3;
  localparam int FLAG_RESIDUAL_EN = 4;

  // -------------------------------------------------------------------
  // VCU micro-op encodings. These mirror microasm.py.
  // -------------------------------------------------------------------
  localparam logic [3:0] VCU_NOP        = 4'h0;
  localparam logic [3:0] VCU_VADD       = 4'h1;
  localparam logic [3:0] VCU_VSUB       = 4'h2;
  localparam logic [3:0] VCU_VMIN       = 4'h3;
  localparam logic [3:0] VCU_VMAX       = 4'h4;
  localparam logic [3:0] VCU_VCMP       = 4'h5;
  localparam logic [3:0] VCU_VMUL       = 4'h6;
  localparam logic [3:0] VCU_VSHIFT     = 4'h7;
  localparam logic [3:0] VCU_VREDSUM    = 4'h8;
  localparam logic [3:0] VCU_VREDMAX    = 4'h9;
  localparam logic [3:0] VCU_VPERMUTE   = 4'ha;
  localparam logic [3:0] VCU_VNONLINEAR = 4'hb;

  localparam logic [1:0] SCU_SDIV = 2'd0;
  localparam logic [1:0] SCU_SMUL = 2'd1;
  localparam logic [1:0] SCU_SADD = 2'd2;

  // -------------------------------------------------------------------
  // Saturation helpers
  // -------------------------------------------------------------------
  function automatic logic signed [15:0] sat16(
      input logic signed [47:0] x
  );
    if (x > 48'sd32767)
      sat16 = 16'sd32767;
    else if (x < -48'sd32768)
      sat16 = -16'sd32768;
    else
      sat16 = x[15:0];
  endfunction

  function automatic logic signed [31:0] sat32(
      input logic signed [47:0] x
  );
    if (x > 48'sd2147483647)
      sat32 = 32'sd2147483647;
    else if (x < -48'sd2147483648)
      sat32 = -32'sd2147483648;
    else
      sat32 = x[31:0];
  endfunction

endpackage
