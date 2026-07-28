// =====================================================================
// File:        rtl/nvu/mpc.sv
// Owner:       zsaghir
// Purpose:     microprogram controller with row/chunk/pass iteration
// =====================================================================
module mpc
  import npe_pkg::*;
#(
  parameter string PROG_FILE = "nvu_prog.hex"
)(
  input  logic clk,
  input  logic rst_n,

  input  logic [5:0]  icu_op,
  input  logic        icu_valid,
  output logic        icu_ready,
  input  logic [7:0]  icu_flags,
  input  logic [31:0] icu_dim_m,
  input  logic [31:0] icu_dim_n,
  output logic        mpc_done,

  // One bundle is presented while bundle_issue is high. nvu_top accepts it
  // when bundle_ready is high and later pulses bundle_done after retirement.
  output logic        bundle_issue,
  input  logic        bundle_ready,
  input  logic        bundle_done,

  output logic [5:0]  active_op,
  output logic [7:0]  current_upc,
  output logic [31:0] elem_offset,
  output logic [31:0] param_offset,
  output logic [LANES-1:0] lane_mask,

  // MPC-owned SRF initialization at each row boundary.
  output logic                     scalar_init_valid,
  output logic [3:0]               scalar_init_addr,
  output logic signed [SREG_W-1:0] scalar_init_data,
  input  logic                     scalar_init_ready,

  // The documented softmax listing uses SADD for the running maximum.
  // nvu_top interprets that one specific bundle as scalar MAX.
  output logic special_smax,

  // LSU slot
  output logic        lsu_req_valid,
  output logic        lsu_req_load,
  output logic        lsu_req_store,
  output mem_id_e     lsu_mem_sel,
  output logic [4:0]  lsu_vrf_reg,
  output logic [2:0]  lsu_region,

  // VCU slots
  output logic        vcu0_valid,
  output logic [3:0]  vcu0_op,
  output logic [4:0]  vcu0_vs0,
  output logic [4:0]  vcu0_vs1,
  output logic [4:0]  vcu0_vd,
  output logic [5:0]  vcu0_imm,
  output logic        vcu0_scalar,

  output logic        vcu1_valid,
  output logic [3:0]  vcu1_op,
  output logic [4:0]  vcu1_vs0,
  output logic [4:0]  vcu1_vs1,
  output logic [4:0]  vcu1_vd,
  output logic [5:0]  vcu1_imm,
  output logic        vcu1_scalar,

  output logic        vcu2_valid,
  output logic [3:0]  vcu2_op,
  output logic [4:0]  vcu2_vs0,
  output logic [4:0]  vcu2_vs1,
  output logic [4:0]  vcu2_vd,
  output logic [5:0]  vcu2_imm,
  output logic        vcu2_scalar,

  // SCU slot
  output logic        scu_start,
  output logic [1:0]  scu_op,
  output logic [3:0]  scu_ss0,
  output logic [3:0]  scu_ss1,
  output logic [3:0]  scu_sd,
  output logic [5:0]  scu_shamt
);

  // -------------------------------------------------------------------
  // Microprogram memory
  //
  // The program image is the only source of microcode. It is generated
  // from the .mprog files by microasm.py and loaded directly here.
  // -------------------------------------------------------------------
  logic [31:0] prog_mem [0:PROG_DEPTH-1];

  initial begin
    if (PROG_FILE == "")
      $fatal(1, "mpc: PROG_FILE must name a valid microprogram image");
    $readmemh(PROG_FILE, prog_mem);
  end

  // -------------------------------------------------------------------
  // Command/iteration state
  // -------------------------------------------------------------------
  typedef enum logic [2:0] {
    ST_IDLE,
    ST_INIT,
    ST_ISSUE,
    ST_WAIT,
    ST_DONE
  } state_e;

  state_e state_q;
  opcode_e opcode_q;
  logic [7:0] flags_q;
  logic [31:0] dim_m_q, dim_n_q;
  logic [7:0] upc_q;
  logic [31:0] row_q, chunk_q, flat_q;
  logic [2:0] init_step_q;

  function automatic logic [7:0] dispatch_upc(input opcode_e op_i);
    case (op_i)
      OP_GELU:      return 8'd0;
      OP_SOFTMAX:   return 8'd16;
      OP_LAYERNORM: return 8'd32;
      OP_VADD:      return 8'd64;
      OP_COPY:      return 8'd80;
      default:      return 8'd0;
    endcase
  endfunction

  localparam logic [63:0] LANES_U64 = LANES;

  logic [31:0] chunks_per_row;
  logic [63:0] chunks_per_row_wide;
  logic [63:0] total_elems;
  logic [63:0] total_chunks;

  always_comb begin
    chunks_per_row_wide = (dim_n_q == 0) ? 64'd1
                          : (64'(dim_n_q) + LANES_U64 - 64'd1) / LANES_U64;
    chunks_per_row = chunks_per_row_wide[31:0];
    total_elems  = 64'(dim_m_q) * 64'(dim_n_q);
    total_chunks = (total_elems == 0) ? 64'd1
                   : (total_elems + LANES_U64 - 64'd1) / LANES_U64;
  end

  // -------------------------------------------------------------------
  // Bundle fetch/decode
  // -------------------------------------------------------------------
  logic [31:0] w0, w1, w2, w3, w4;
  integer word_base;

  always_comb begin
    word_base = int'(upc_q) * 5;
    w0 = prog_mem[word_base+0];
    w1 = prog_mem[word_base+1];
    w2 = prog_mem[word_base+2];
    w3 = prog_mem[word_base+3];
    w4 = prog_mem[word_base+4];
  end

  logic halt_flag, skipres_flag;
  logic [2:0] region_sel;
  logic [11:0] lsu_slot;
  logic [23:0] scu_slot;
  logic [31:0] vcu0_slot, vcu1_slot, vcu2_slot;

  assign halt_flag    = w0[31];
  assign skipres_flag = w0[23];
  assign region_sel   = w0[22:20];
  assign lsu_slot     = w0[19:8];
  assign scu_slot     = {w0[7:0], w1[31:16]};
  assign vcu0_slot    = {w1[15:0], w2[31:16]};
  assign vcu1_slot    = {w2[15:0], w3[31:16]};
  assign vcu2_slot    = {w3[15:0], w4[15:0]};

  logic skip_bundle;
  assign skip_bundle = skipres_flag && !flags_q[FLAG_RESIDUAL_EN];

  task automatic decode_vcu(
      input logic [31:0] slot,
      output logic valid,
      output logic [3:0] op_o,
      output logic [4:0] vs0_o,
      output logic [4:0] vs1_o,
      output logic [4:0] vd_o,
      output logic [5:0] imm_o,
      output logic scalar_o
  );
    begin
      valid    = slot[0];
      op_o     = slot[4:1];
      vs0_o    = slot[11:7];
      vs1_o    = slot[16:12];
      vd_o     = slot[21:17];
      imm_o    = slot[27:22];
      scalar_o = slot[28];
    end
  endtask

  // -------------------------------------------------------------------
  // Address offsets and tail mask
  // -------------------------------------------------------------------
  logic rowwise;
  logic [63:0] mask_base, mask_limit;
  logic [63:0] element_offset_wide;
  logic [63:0] param_offset_wide;

  always_comb begin
    rowwise = (opcode_q == OP_SOFTMAX) || (opcode_q == OP_LAYERNORM);
    if (rowwise) begin
      element_offset_wide = 64'(row_q) * 64'(dim_n_q)
                            + 64'(chunk_q) * LANES_U64;
      mask_base  = 64'(chunk_q) * LANES_U64;
      mask_limit = 64'(dim_n_q);
    end else begin
      element_offset_wide = 64'(flat_q) * LANES_U64;
      mask_base  = 64'(flat_q) * LANES_U64;
      mask_limit = total_elems;
    end

    param_offset_wide = 64'(chunk_q) * LANES_U64;
    elem_offset  = element_offset_wide[31:0];
    param_offset = param_offset_wide[31:0];
    for (int i = 0; i < LANES; i++)
      lane_mask[i] = ((mask_base + 64'(i)) < mask_limit);
  end

  // -------------------------------------------------------------------
  // Row scalar initialization
  // -------------------------------------------------------------------
  always_comb begin
    scalar_init_valid = (state_q == ST_INIT);
    scalar_init_addr  = '0;
    scalar_init_data  = '0;

    if (opcode_q == OP_SOFTMAX) begin
      unique case (init_step_q)
        3'd0: begin scalar_init_addr = 4'd1;
                    scalar_init_data = {1'b1,{(SREG_W-1){1'b0}}}; end
        3'd1: begin scalar_init_addr = 4'd3; scalar_init_data = '0; end
        default: begin
          scalar_init_addr = 4'd15;
          scalar_init_data = {{(SREG_W-32){1'b0}}, dim_n_q};
        end
      endcase
    end else if (opcode_q == OP_LAYERNORM) begin
      unique case (init_step_q)
        3'd0: begin scalar_init_addr = 4'd1; scalar_init_data = '0; end
        3'd1: begin scalar_init_addr = 4'd5; scalar_init_data = '0; end
        3'd2: begin scalar_init_addr = 4'd15;
                    scalar_init_data = {{(SREG_W-32){1'b0}}, dim_n_q}; end
        default: begin scalar_init_addr = 4'd7; scalar_init_data = LN_EPS_Q; end
      endcase
    end
  end

  // -------------------------------------------------------------------
  // State transitions and microprogram loop boundaries
  // -------------------------------------------------------------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q     <= ST_IDLE;
      opcode_q    <= OP_NOP;
      flags_q     <= '0;
      dim_m_q     <= '0;
      dim_n_q     <= '0;
      upc_q       <= '0;
      row_q       <= '0;
      chunk_q     <= '0;
      flat_q      <= '0;
      init_step_q <= '0;
    end else begin
      unique case (state_q)
        ST_IDLE: begin
          if (icu_valid) begin
            opcode_q    <= opcode_e'(icu_op);
            flags_q     <= icu_flags;
            dim_m_q     <= icu_dim_m;
            dim_n_q     <= icu_dim_n;
            upc_q       <= dispatch_upc(opcode_e'(icu_op));
            row_q       <= '0;
            chunk_q     <= '0;
            flat_q      <= '0;
            init_step_q <= '0;
            if ((opcode_e'(icu_op) == OP_SOFTMAX) ||
                (opcode_e'(icu_op) == OP_LAYERNORM))
              state_q <= ST_INIT;
            else if ((opcode_e'(icu_op) == OP_GELU) ||
                     (opcode_e'(icu_op) == OP_VADD) ||
                     (opcode_e'(icu_op) == OP_COPY))
              state_q <= ST_ISSUE;
            else
              state_q <= ST_DONE;
          end
        end

        ST_INIT: begin
          if (scalar_init_valid && scalar_init_ready) begin
            if (((opcode_q == OP_SOFTMAX) && (init_step_q == 3'd2)) ||
                ((opcode_q == OP_LAYERNORM) && (init_step_q == 3'd3))) begin
              init_step_q <= '0;
              state_q <= ST_ISSUE;
            end else begin
              init_step_q <= init_step_q + 1'b1;
            end
          end
        end

        ST_ISSUE: begin
          if (halt_flag) begin
            state_q <= ST_DONE;
          end else if (skip_bundle) begin
            upc_q <= upc_q + 1'b1;
          end else if (bundle_ready) begin
            state_q <= ST_WAIT;
          end
        end

        ST_WAIT: begin
          if (bundle_done) begin
            state_q <= ST_ISSUE;
            unique case (opcode_q)
              OP_GELU: begin
                if (upc_q == 8'd1) begin
                  if ((64'(flat_q) + 1) < total_chunks) begin
                    flat_q <= flat_q + 1'b1;
                    upc_q  <= 8'd0;
                  end else upc_q <= 8'd2;
                end else upc_q <= upc_q + 1'b1;
              end

              OP_VADD: begin
                if (upc_q == 8'd66) begin
                  if ((64'(flat_q) + 1) < total_chunks) begin
                    flat_q <= flat_q + 1'b1;
                    upc_q  <= 8'd64;
                  end else upc_q <= 8'd67;
                end else upc_q <= upc_q + 1'b1;
              end

              OP_COPY: begin
                if (upc_q == 8'd81) begin
                  if ((64'(flat_q) + 1) < total_chunks) begin
                    flat_q <= flat_q + 1'b1;
                    upc_q  <= 8'd80;
                  end else upc_q <= 8'd82;
                end else upc_q <= upc_q + 1'b1;
              end

              OP_SOFTMAX: begin
                unique case (upc_q)
                  8'd18: begin
                    if ((chunk_q + 1) < chunks_per_row) begin
                      chunk_q <= chunk_q + 1'b1; upc_q <= 8'd16;
                    end else begin chunk_q <= '0; upc_q <= 8'd19; end
                  end
                  8'd22: begin
                    if ((chunk_q + 1) < chunks_per_row) begin
                      chunk_q <= chunk_q + 1'b1; upc_q <= 8'd19;
                    end else begin chunk_q <= '0; upc_q <= 8'd23; end
                  end
                  8'd23: begin chunk_q <= '0; upc_q <= 8'd24; end
                  8'd25: begin
                    if ((chunk_q + 1) < chunks_per_row) begin
                      chunk_q <= chunk_q + 1'b1; upc_q <= 8'd24;
                    end else if ((row_q + 1) < dim_m_q) begin
                      row_q <= row_q + 1'b1;
                      chunk_q <= '0;
                      upc_q <= 8'd16;
                      init_step_q <= '0;
                      state_q <= ST_INIT;
                    end else begin chunk_q <= '0; upc_q <= 8'd26; end
                  end
                  default: upc_q <= upc_q + 1'b1;
                endcase
              end

              OP_LAYERNORM: begin
                unique case (upc_q)
                  8'd36: begin
                    if ((chunk_q + 1) < chunks_per_row) begin
                      chunk_q <= chunk_q + 1'b1; upc_q <= 8'd32;
                    end else begin chunk_q <= '0; upc_q <= 8'd37; end
                  end
                  8'd38: begin chunk_q <= '0; upc_q <= 8'd39; end
                  8'd42: begin
                    if ((chunk_q + 1) < chunks_per_row) begin
                      chunk_q <= chunk_q + 1'b1; upc_q <= 8'd39;
                    end else begin chunk_q <= '0; upc_q <= 8'd43; end
                  end
                  8'd45: begin chunk_q <= '0; upc_q <= 8'd46; end
                  8'd49: begin
                    if ((chunk_q + 1) < chunks_per_row) begin
                      chunk_q <= chunk_q + 1'b1; upc_q <= 8'd46;
                    end else if ((row_q + 1) < dim_m_q) begin
                      row_q <= row_q + 1'b1;
                      chunk_q <= '0;
                      upc_q <= 8'd32;
                      init_step_q <= '0;
                      state_q <= ST_INIT;
                    end else begin chunk_q <= '0; upc_q <= 8'd50; end
                  end
                  default: upc_q <= upc_q + 1'b1;
                endcase
              end

              default: upc_q <= upc_q + 1'b1;
            endcase
          end
        end

        ST_DONE: state_q <= ST_IDLE;
        default: state_q <= ST_IDLE;
      endcase
    end
  end

  // -------------------------------------------------------------------
  // Decoded bundle outputs
  // -------------------------------------------------------------------
  logic issue_active;
  assign issue_active = (state_q == ST_ISSUE) && !halt_flag && !skip_bundle;
  assign bundle_issue = issue_active;
  assign icu_ready    = (state_q == ST_IDLE);
  assign mpc_done     = (state_q == ST_DONE);
  assign active_op    = opcode_q;
  assign current_upc  = upc_q;
  assign special_smax = issue_active && (opcode_q == OP_SOFTMAX)
                        && (upc_q == 8'd18) && scu_slot[0];

  always_comb begin
    lsu_req_valid = issue_active && lsu_slot[0];
    lsu_req_load  = lsu_slot[1];
    lsu_req_store = lsu_slot[2];
    lsu_mem_sel   = mem_id_e'(lsu_slot[4:3]);
    lsu_vrf_reg   = lsu_slot[9:5];
    lsu_region    = region_sel;
  end

  always_comb begin
    logic valid;
    decode_vcu(vcu0_slot, valid, vcu0_op, vcu0_vs0, vcu0_vs1,
               vcu0_vd, vcu0_imm, vcu0_scalar);
    vcu0_valid = issue_active && valid;
  end

  always_comb begin
    logic valid;
    decode_vcu(vcu1_slot, valid, vcu1_op, vcu1_vs0, vcu1_vs1,
               vcu1_vd, vcu1_imm, vcu1_scalar);
    vcu1_valid = issue_active && valid;
  end

  always_comb begin
    logic valid;
    decode_vcu(vcu2_slot, valid, vcu2_op, vcu2_vs0, vcu2_vs1,
               vcu2_vd, vcu2_imm, vcu2_scalar);
    vcu2_valid = issue_active && valid;
  end

  always_comb begin
    scu_start = issue_active && scu_slot[0];
    scu_op    = scu_slot[2:1];
    scu_ss0   = scu_slot[6:3];
    scu_ss1   = scu_slot[10:7];
    scu_sd    = scu_slot[14:11];
    scu_shamt = scu_slot[20:15];
  end

endmodule
