// =====================================================================
// File:        rtl/mmu/mmu_top.sv
// Owner:       j782yang
// Purpose:     MMU wrapper; valid/ready; NUM_PE param
// Depends on:  mmu_pipeline.sv, handshake_if.sv
// Integration: into npe_top; reads MIB, writes MMEM
// Tested by:   integration L2/L3
// Tools:       verilator, cocotb, gtkwave
// =====================================================================

module mmu_top #(
  parameter int NUM_PE         = 128,
  parameter int MACS_PER_PE    = 16,
  parameter int DATA_WIDTH     = 16,
  parameter int MMEM_WIDTH     = 16,
  parameter int ADDR_WIDTH     = 30,
  parameter int INST_WIDTH     = 256,
  parameter int STATUS_WIDTH   = 32,
  parameter int MIB_DATA_WIDTH = NUM_PE * MACS_PER_PE * DATA_WIDTH
) (
  input  logic                         clk,
  input  logic                         rst_n,

  input  logic                         cmd_valid_i,
  output logic                         cmd_ready_o,
  input  logic [INST_WIDTH-1:0]        cmd_data_i,
  input  logic [ADDR_WIDTH-1:0]        cmd_addr_i,
  input  logic                         cmd_last_i,

  input  logic                         mib_valid_i,
  output logic                         mib_ready_o,
  input  logic [MIB_DATA_WIDTH-1:0]    mib_data_i,
  input  logic [ADDR_WIDTH-1:0]        mib_addr_i,
  input  logic                         mib_last_i,

  output logic                         mmem_valid_o,
  input  logic                         mmem_ready_i,
  output logic [MMEM_WIDTH-1:0]        mmem_data_o,
  output logic [ADDR_WIDTH-1:0]        mmem_addr_o,
  output logic                         mmem_last_o,

  output logic                         done_valid_o,
  input  logic                         done_ready_i,
  output logic [STATUS_WIDTH-1:0]      done_data_o,
  output logic [ADDR_WIDTH-1:0]        done_addr_o,
  output logic                         done_last_o,

  output logic                         busy_o,
  output logic                         error_o
);

  localparam logic [5:0] OPCODE_MATMUL = 6'h10;
  localparam logic [1:0] MEM_MMEM      = 2'b10;

  typedef enum logic [1:0] {
    STATE_IDLE,
    STATE_WAIT_MIB,
    STATE_WRITE_MMEM,
    STATE_DONE
  } state_e;

  state_e state_q;

  logic [ADDR_WIDTH-1:0] dst_addr_q;
  logic [ADDR_WIDTH-1:0] cmd_addr_q;
  logic [MMEM_WIDTH-1:0] write_data_q;
  logic [ADDR_WIDTH-1:0] write_addr_q;
  logic                  write_last_q;
  logic                  cmd_last_q;
  logic                  error_q;
  logic                  cmd_parity_q;
  logic                  mib_parity_q;
  logic [5:0]            cmd_opcode_q;
  logic [1:0]            cmd_dtype_q;
  logic [7:0]            cmd_flags_q;

  wire [5:0]             cmd_opcode = cmd_data_i[31:26];
  wire [1:0]             cmd_dtype  = cmd_data_i[25:24];
  wire [7:0]             cmd_flags  = cmd_data_i[23:16];
  wire [1:0]             cmd_dst_mem = cmd_data_i[63:62];
  wire [ADDR_WIDTH-1:0]  cmd_dst_addr = cmd_data_i[32 +: ADDR_WIDTH];
  wire                   cmd_error = (cmd_opcode != OPCODE_MATMUL) ||
                                     (cmd_dst_mem != MEM_MMEM);

  wire cmd_fire  = cmd_valid_i && cmd_ready_o;
  wire mib_fire  = mib_valid_i && mib_ready_o;
  wire mmem_fire = mmem_valid_o && mmem_ready_i;
  wire done_fire = done_valid_o && done_ready_i;

  assign cmd_ready_o   = (state_q == STATE_IDLE);
  assign mib_ready_o   = (state_q == STATE_WAIT_MIB);
  assign mmem_valid_o  = (state_q == STATE_WRITE_MMEM);
  assign mmem_data_o   = write_data_q;
  assign mmem_addr_o   = write_addr_q;
  assign mmem_last_o   = write_last_q;
  assign done_valid_o  = (state_q == STATE_DONE);
  assign done_data_o   = {{(STATUS_WIDTH-19){1'b0}}, error_q, cmd_parity_q,
                          mib_parity_q, cmd_opcode_q, cmd_dtype_q, cmd_flags_q};
  assign done_addr_o   = cmd_addr_q;
  assign done_last_o   = cmd_last_q;
  assign busy_o        = (state_q != STATE_IDLE);
  assign error_o       = error_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q      <= STATE_IDLE;
      dst_addr_q   <= '0;
      cmd_addr_q   <= '0;
      write_data_q <= '0;
      write_addr_q <= '0;
      write_last_q <= 1'b0;
      cmd_last_q   <= 1'b0;
      error_q      <= 1'b0;
      cmd_parity_q <= 1'b0;
      mib_parity_q <= 1'b0;
      cmd_opcode_q <= '0;
      cmd_dtype_q  <= '0;
      cmd_flags_q  <= '0;
    end else begin
      unique case (state_q)
        STATE_IDLE: begin
          if (cmd_fire) begin
            dst_addr_q <= cmd_dst_addr;
            cmd_addr_q <= cmd_addr_i;
            cmd_last_q <= cmd_last_i;
            error_q    <= cmd_error;
            cmd_parity_q <= ^cmd_data_i;
            cmd_opcode_q <= cmd_opcode;
            cmd_dtype_q  <= cmd_dtype;
            cmd_flags_q  <= cmd_flags;
            state_q    <= cmd_error ? STATE_DONE : STATE_WAIT_MIB;
          end
        end

        STATE_WAIT_MIB: begin
          if (mib_fire) begin
            write_data_q <= mib_data_i[MMEM_WIDTH-1:0];
            write_addr_q <= dst_addr_q + mib_addr_i;
            write_last_q <= mib_last_i;
            mib_parity_q <= ^mib_data_i;
            state_q      <= STATE_WRITE_MMEM;
          end
        end

        STATE_WRITE_MMEM: begin
          if (mmem_fire) begin
            state_q <= STATE_DONE;
          end
        end

        STATE_DONE: begin
          if (done_fire) begin
            state_q <= STATE_IDLE;
          end
        end

        default: begin
          state_q <= STATE_IDLE;
        end
      endcase
    end
  end

endmodule
