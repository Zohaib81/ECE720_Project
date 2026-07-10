// =====================================================================
// File:        rtl/common/npe_pkg.sv
// Owner:       zsaghir
// Purpose:     params, typedefs, opcode enums (single SV source)
// Depends on:  mirrors sim/config.py + docs/isa_spec.md
// Integration: imported by every RTL file
// Tested by:   -
// Tools:       verilator
// =====================================================================
// -> Perform the following command to use npe_pkg <-
// -> "import npe_pkg::*", where "*" specifies the entire script 
// -> 
package npe_pkg;

//=======================================
// Defining Global Parameters & TypeDefs
//=======================================

// Lanes
  localparam int LANES = 8;

// MMU
  localparam int NUM_PE      = 128; // Number of Processing Elements (PEs)
  localparam int NUM_PE_SIM  = 8; // Smaller sample for faster simulation in RTL
  localparam int MACS_PER_PE = 16; // Number of Multiply and Accumulate Units (MACs) Per PE
  localparam int NUM_MULT    = NUM_PE * MACS_PER_PE; // Total number of multiplications
  localparam int ELEM_W      = 16;
  localparam int VEC_W       = 16;
  localparam int ACC_W       = 48;

// NVU
  localparam int VRWIDTH      = 512; // Vector Lane Width
  localparam int NUM_VREGS    = 32; // Vector Registers
  localparam int ADDRWIDTH    = $clog2(NUM_VREGS); // Address Width of Vector Register
  localparam int NVU_DISPATCH = 5; // Max Micro-Ops Dispatched Per Cycle by Microprogram Controller (MPC)
  
// PWL Approximation
/*
Each word is 16-bits (XXXX) 1-33, 34-66, 67-98
word 0: stores # segments
word 1 -> (PWL_MAX_SEGMENTS+1): kx[0,...,PWL_MAX_SEGMENTS] -> Each word stores knot sample 'x'
word (PWL_MAX_SEGMENTS+2) -> (2*PWL_MAX_SEGMENTS+2): kv[0,...,PWL_MAX_SEGMENTS] -> Each word stores nodal value at knot 'x'
word (2*PWL_MAX_SEGMENTS+3) -> (3*PWL_MAX_SEGMENTS+2): slope[0,...,PWL_MAX_SEGMENTS-1] -> Each word stores calculated slope between two segements
*/
  localparam int PWL_MAX_SEGMENTS = 16; // Max Allowed Non-Uniform Sections Per Function
  localparam int PWL_MEM_DEPTH = 3 * PWL_MAX_SEGMENTS + 3; // 3 x 32 + 3(1) = 99
  localparam int FRAC = 8;
  
  // Non-Linear Functions
  typedef enum logic [1:0] {
    PWL_GELU  = 2'b00, 
    PWL_EXP   = 2'b01, 
    PWL_RSQRT = 2'b10
  } nlin_fns_e;
  
// BERT-Base Workload
  localparam int HIDDEN           = 768;           // Hidden Dimension
  localparam int HEADS            = 12;            // Attention Heads
  localparam int HEAD_DIM         = HIDDEN / HEADS;
  localparam int FFN_DIM          = 3072;          // Feed-Forward Inner Dimension
  localparam int NUM_LAYERS       = 12;            // Encoder Layers
  localparam int SEQ_LEN          = 128;           // Sequence Length
  localparam int ATTN_SCALE_SHIFT = 3;             // Attention Scaling
  
  // Memory IDs
  typedef enum logic [1:0] {
    MEM_EXT  = 2'b00,
    MEM_MIB  =  2'b01,
    MEM_MMEM = 2'b10,
    MEM_NMEM = 2'b11
  } mem_id_e;

// Data Widths
  localparam int MMU_WIDTH = 16;
  localparam int MMEM_WIDTH = 16;
  
// MPC
  localparam int PROG_DEPTH = 512;
  
// Memory Address Widths
  localparam int EXT_AW = 24;
  localparam int MIB_AW = 22;
  localparam int MMEM_AW = 19;
  localparam int NMEM_AW = 19;
  localparam int BUS_ELEMS = 8;

// dtype codes / NVU Widths
  typedef enum logic [1:0] {
    DTYPE_INT8  = 2'b00,
    DTYPE_INT16 = 2'b01,
    DTYPE_INT32 = 2'b10,
    DTYPE_INT64 = 2'b11
  } dtype_e;
  
  function automatic int dtype_width(dtype_e dt);
    case (dt)
      DTYPE_INT8:  return 8;
      DTYPE_INT16: return 16;
      DTYPE_INT32: return 32;
      DTYPE_INT64: return 64;
    endcase
  endfunction

  localparam int SREG_W    = 64; // Scalar Register Width (support 64-bit operations)
  localparam int NUM_SREGS = 32; // Number of Scalar Registers (Matching VRF)

//=============================
// Defining Instruction Format
//=============================
// Each instruction is 8 words x 32-bits = 256 bits
/*
 word  bits      field        meaning
 ----  --------  -----------  -------------------------------------------------------
 W0    [31:26]   opcode  (6)  see 3
       [25:24]   dtype   (2)  see 1.2
       [23:16]   flags   (8)  see 2.1
       [15:0]    rsvd    (16) 0 for v1 (version/extension space)
 W1    [31:30]   dst.mem (2)   memory id of destination
       [29:0]    dst.addr(30)  element base address in that memory
 W2    [31:30]   s0.mem  (2)   source-0 memory id
       [29:0]    s0.addr (30)
 W3    [31:30]   s1.mem  (2)   source-1 memory id (unused ops set 0)
       [29:0]    s1.addr (30)
 W4    [31:0]    dim_M   (32)  rows of dst / src0
 W5    [31:0]    dim_N   (32)  cols of dst / src1
 W6    [31:0]    dim_K   (32)  contraction dim (matmul) / unused otherwise
 W7    [31:0]    imm     (32)  opcode-specific (bias addr / scale shift / param addr / head)
*/

  // Opcodes -> W0 [31:26]
  typedef enum logic [5:0] {
    OP_NOP        = 6'b000000, // 0x00
    OP_LOAD       = 6'b000001, // 0x01
    OP_STORE      = 6'b000010, // 0x02
    OP_MATMUL     = 6'b010000, // 0x10
    OP_GELU       = 6'b100000, // 0x20
    OP_SOFTMAX    = 6'b100001, // 0x21
    OP_LAYERNORM  = 6'b100010, // 0x22
    OP_VADD       = 6'b100011, // 0x23
    OP_COPY       = 6'b100100, // 0x24
    OP_HALT       = 6'b111111  // 0x3F
  } opcode_e;
  
  localparam int DIM_WIDTH   = 32;
  localparam int MEMID_WIDTH = 2;
  localparam int ADDR_WIDTH  = 30;
  localparam int FLAGS_WIDTH = 8;
  localparam int RSVD_WIDTH  = 16;
  
  typedef struct packed {
    logic [DIM_WIDTH-1:0]    imm;       // W7 [31:0]
    logic [DIM_WIDTH-1:0]    dim_K;     // W6 [31:0]
    logic [DIM_WIDTH-1:0]    dim_N;     // W5 [31:0]
    logic [DIM_WIDTH-1:0]    dim_M;     // W4 [31:0]
    mem_id_e                 s1_mem;    // W3 [31:30]
    logic [ADDR_WIDTH-1:0]   s1_addr;   // W3 [29:0]
    mem_id_e                 s0_mem;    // W2 [31:30]
    logic [ADDR_WIDTH-1:0]   s0_addr;   // W2 [29:0]
    mem_id_e                 dst_mem;   // W1 [31:30]
    logic [ADDR_WIDTH-1:0]   dst_addr;  // W1 [29:0]
    opcode_e                 opcode;    // W0 [31:26] 
    dtype_e                  dtype;     // W0 [25:24]
    logic [FLAGS_WIDTH-1:0]  flags;     // W0 [23:16]
    logic [RSVD_WIDTH-1:0]   rsvd;      // W0 [15:0]  
  } instr_t;
  
  // *dtypes defined above*
  
  // Flag specific fields (in another module, can do instr.flags["FLAG_PARAM"] to get specific flag bit
  localparam int FLG_BIAS         = 0; 
  localparam int TRANSPOSE        = 1;
  localparam int SCALE            = 2;
  localparam int ACC              = 3;
  localparam int FLAG_RESIDUAL_EN = 4;
  
   // saturate a wide signed value to ELEM_W bits
  function automatic logic signed [15:0] sat16(input logic signed [47:0] x);
    if (x > 48'sd32767)       sat16 = 16'sd32767;
    else if (x < -48'sd32768) sat16 = -16'sd32768;
    else                      sat16 = x[15:0];
  endfunction

  function automatic logic signed [31:0] sat32(input logic signed [47:0] x);
    if (x > 48'sd2147483647)       sat32 = 32'sd2147483647;
    else if (x < -48'sd2147483648) sat32 = -32'sd2147483648;
    else                           sat32 = x[31:0];
    
endpackage
