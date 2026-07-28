// =====================================================================
// File:        rtl/nvu/nvu_top.sv
// Owner:       zsaghir
// Purpose:     microprogram-driven nonlinear vector unit top
// =====================================================================
module nvu_top
  import npe_pkg::*;
#(
  parameter string MPROG_FILE = "nvu_prog.hex",
  parameter string GELU_FILE  = "gelu.hex",
  parameter string EXP_FILE   = "exp.hex",
  parameter string RSQRT_FILE = "rsqrt.hex"
)(
  input  logic clk,
  input  logic rst_n,

  input  logic        cmd_valid,
  output logic        cmd_ready,
  input  logic [5:0]  op,
  input  logic [7:0]  flags,
  input  logic [1:0]  dst_mem,
  input  logic [29:0] dst_addr,
  input  logic [1:0]  s0_mem,
  input  logic [29:0] s0_addr,
  input  logic [1:0]  s1_mem,
  input  logic [29:0] s1_addr,
  input  logic [31:0] dim_m,
  input  logic [31:0] dim_n,
  input  logic [31:0] imm,
  output logic        done,

  output logic [MMEM_AW-1:0]       mmem_base,
  input  logic signed [ELEM_W-1:0] mmem_rdata [LANES],

  output logic [NMEM_AW-1:0]       nmem_rbase,
  input  logic signed [ELEM_W-1:0] nmem_rdata [LANES],
  output logic                      nmem_we,
  output logic [NMEM_AW-1:0]       nmem_wbase,
  output logic signed [ELEM_W-1:0] nmem_wdata [LANES],

  output logic [MIB_AW-1:0]        mib_rbase,
  input  logic signed [ELEM_W-1:0] mib_rdata [LANES],
  output logic                      mib_we,
  output logic [MIB_AW-1:0]        mib_base,
  output logic signed [ELEM_W-1:0] mib_wdata [LANES]
);

  localparam int VRF_AW = $clog2(NUM_VREGS);
  localparam int SRF_AW = $clog2(NUM_SREGS);

  // ------------------------------------------------------------------
  // Latched ISA command context
  // ------------------------------------------------------------------
  mem_id_e dst_mem_q, s0_mem_q, s1_mem_q;
  logic [29:0] dst_addr_q, s0_addr_q, s1_addr_q;
  logic [31:0] dim_m_q, dim_n_q, imm_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      dst_mem_q  <= MEM_NMEM;
      s0_mem_q   <= MEM_MMEM;
      s1_mem_q   <= MEM_NMEM;
      dst_addr_q <= '0;
      s0_addr_q  <= '0;
      s1_addr_q  <= '0;
      dim_m_q    <= '0;
      dim_n_q    <= '0;
      imm_q      <= '0;
    end else if (cmd_valid && cmd_ready) begin
      dst_mem_q  <= mem_id_e'(dst_mem);
      s0_mem_q   <= mem_id_e'(s0_mem);
      s1_mem_q   <= mem_id_e'(s1_mem);
      dst_addr_q <= dst_addr;
      s0_addr_q  <= s0_addr;
      s1_addr_q  <= s1_addr;
      dim_m_q    <= dim_m;
      dim_n_q    <= dim_n;
      imm_q      <= imm;
    end
  end

  // ------------------------------------------------------------------
  // MPC interface
  // ------------------------------------------------------------------
  logic bundle_issue, bundle_ready, bundle_done, bundle_fire;
  logic [5:0] active_op;
  logic [7:0] current_upc;
  logic [31:0] elem_offset, param_offset;
  logic [LANES-1:0] lane_mask;
  logic scalar_init_valid, scalar_init_ready;
  logic [3:0] scalar_init_addr;
  logic signed [SREG_W-1:0] scalar_init_data;
  logic special_smax;

  logic lsu_req_valid, lsu_req_load, lsu_req_store;
  mem_id_e lsu_mem_sel;
  logic [4:0] lsu_vrf_reg;
  logic [2:0] lsu_region;

  logic vcu0_valid, vcu1_valid, vcu2_valid;
  logic [3:0] vcu0_op, vcu1_op, vcu2_op;
  logic [4:0] vcu0_vs0, vcu0_vs1, vcu0_vd;
  logic [4:0] vcu1_vs0, vcu1_vs1, vcu1_vd;
  logic [4:0] vcu2_vs0, vcu2_vs1, vcu2_vd;
  logic [5:0] vcu0_imm, vcu1_imm, vcu2_imm;
  logic vcu0_scalar, vcu1_scalar, vcu2_scalar;

  logic scu_start;
  logic [1:0] scu_op;
  logic [3:0] scu_ss0, scu_ss1, scu_sd;
  logic [5:0] scu_shamt;

  mpc #(.PROG_FILE(MPROG_FILE)) u_mpc (
    .clk(clk), .rst_n(rst_n),
    .icu_op(op), .icu_valid(cmd_valid), .icu_ready(cmd_ready),
    .icu_flags(flags), .icu_dim_m(dim_m), .icu_dim_n(dim_n),
    .mpc_done(done),
    .bundle_issue(bundle_issue), .bundle_ready(bundle_ready),
    .bundle_done(bundle_done),
    .active_op(active_op), .current_upc(current_upc),
    .elem_offset(elem_offset), .param_offset(param_offset),
    .lane_mask(lane_mask),
    .scalar_init_valid(scalar_init_valid),
    .scalar_init_addr(scalar_init_addr),
    .scalar_init_data(scalar_init_data),
    .scalar_init_ready(scalar_init_ready),
    .special_smax(special_smax),
    .lsu_req_valid(lsu_req_valid), .lsu_req_load(lsu_req_load),
    .lsu_req_store(lsu_req_store), .lsu_mem_sel(lsu_mem_sel),
    .lsu_vrf_reg(lsu_vrf_reg), .lsu_region(lsu_region),
    .vcu0_valid(vcu0_valid), .vcu0_op(vcu0_op),
    .vcu0_vs0(vcu0_vs0), .vcu0_vs1(vcu0_vs1), .vcu0_vd(vcu0_vd),
    .vcu0_imm(vcu0_imm), .vcu0_scalar(vcu0_scalar),
    .vcu1_valid(vcu1_valid), .vcu1_op(vcu1_op),
    .vcu1_vs0(vcu1_vs0), .vcu1_vs1(vcu1_vs1), .vcu1_vd(vcu1_vd),
    .vcu1_imm(vcu1_imm), .vcu1_scalar(vcu1_scalar),
    .vcu2_valid(vcu2_valid), .vcu2_op(vcu2_op),
    .vcu2_vs0(vcu2_vs0), .vcu2_vs1(vcu2_vs1), .vcu2_vd(vcu2_vd),
    .vcu2_imm(vcu2_imm), .vcu2_scalar(vcu2_scalar),
    .scu_start(scu_start), .scu_op(scu_op),
    .scu_ss0(scu_ss0), .scu_ss1(scu_ss1), .scu_sd(scu_sd),
    .scu_shamt(scu_shamt)
  );

  assign scalar_init_ready = 1'b1;

  // ------------------------------------------------------------------
  // Address selection for the currently presented bundle
  // ------------------------------------------------------------------
  mem_id_e effective_mem_live;
  logic [31:0] selected_base_live, selected_offset_live;
  logic [31:0] effective_addr_live;

  always_comb begin
    effective_mem_live   = lsu_mem_sel;
    selected_base_live   = '0;
    selected_offset_live = elem_offset;

    unique case (lsu_region)
      3'd0: begin
        effective_mem_live = s0_mem_q;
        selected_base_live = {2'b0, s0_addr_q};
      end
      3'd1: begin
        effective_mem_live = s1_mem_q;
        selected_base_live = {2'b0, s1_addr_q};
      end
      3'd2: begin
        effective_mem_live = dst_mem_q;
        selected_base_live = {2'b0, dst_addr_q};
      end
      3'd3: begin
        effective_mem_live   = MEM_NMEM;
        selected_base_live   = imm_q;
        selected_offset_live = param_offset;
      end
      3'd4: begin
        effective_mem_live   = MEM_NMEM;
        selected_base_live   = imm_q + dim_n_q;
        selected_offset_live = param_offset;
      end
      default: begin
        effective_mem_live   = lsu_mem_sel;
        selected_base_live   = '0;
        selected_offset_live = elem_offset;
      end
    endcase
  end

  assign effective_addr_live = selected_base_live + selected_offset_live;

  // ------------------------------------------------------------------
  // Latch one complete VLIW bundle. The bundle executor below performs
  // LOAD first, then VCU0/1/2 in program order, then SCU, then STORE.
  // This preserves dependencies while retaining all existing VCU units.
  // ------------------------------------------------------------------
  logic lsu_valid_q, lsu_load_q, lsu_store_q;
  mem_id_e lsu_mem_q;
  logic [4:0] lsu_reg_q;
  logic [31:0] lsu_addr_q;

  logic v0_valid_q, v1_valid_q, v2_valid_q;
  logic [3:0] v0_op_q, v1_op_q, v2_op_q;
  logic [4:0] v0_vs0_q, v0_vs1_q, v0_vd_q;
  logic [4:0] v1_vs0_q, v1_vs1_q, v1_vd_q;
  logic [4:0] v2_vs0_q, v2_vs1_q, v2_vd_q;
  logic [5:0] v0_imm_q, v1_imm_q, v2_imm_q;
  logic v0_scalar_q, v1_scalar_q, v2_scalar_q;

  logic scu_valid_q, special_smax_q;
  logic [1:0] scu_op_q;
  logic [3:0] scu_ss0_q, scu_ss1_q, scu_sd_q;
  logic [5:0] scu_shamt_q;
  logic [LANES-1:0] lane_mask_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      lsu_valid_q    <= 1'b0;
      lsu_load_q     <= 1'b0;
      lsu_store_q    <= 1'b0;
      lsu_mem_q      <= MEM_NMEM;
      lsu_reg_q      <= '0;
      lsu_addr_q     <= '0;
      v0_valid_q     <= 1'b0;
      v1_valid_q     <= 1'b0;
      v2_valid_q     <= 1'b0;
      v0_op_q        <= VCU_NOP;
      v1_op_q        <= VCU_NOP;
      v2_op_q        <= VCU_NOP;
      v0_vs0_q       <= '0;
      v0_vs1_q       <= '0;
      v0_vd_q        <= '0;
      v1_vs0_q       <= '0;
      v1_vs1_q       <= '0;
      v1_vd_q        <= '0;
      v2_vs0_q       <= '0;
      v2_vs1_q       <= '0;
      v2_vd_q        <= '0;
      v0_imm_q       <= '0;
      v1_imm_q       <= '0;
      v2_imm_q       <= '0;
      v0_scalar_q    <= 1'b0;
      v1_scalar_q    <= 1'b0;
      v2_scalar_q    <= 1'b0;
      scu_valid_q    <= 1'b0;
      special_smax_q <= 1'b0;
      scu_op_q       <= '0;
      scu_ss0_q      <= '0;
      scu_ss1_q      <= '0;
      scu_sd_q       <= '0;
      scu_shamt_q    <= '0;
      lane_mask_q    <= '0;
    end else if (bundle_fire) begin
      lsu_valid_q <= lsu_req_valid;
      lsu_load_q  <= lsu_req_load;
      lsu_store_q <= lsu_req_store;
      lsu_mem_q   <= effective_mem_live;
      lsu_reg_q   <= lsu_vrf_reg;
      lsu_addr_q  <= effective_addr_live;

      v0_valid_q  <= vcu0_valid;
      v0_op_q     <= vcu0_op;
      v0_vs0_q    <= vcu0_vs0;
      v0_vs1_q    <= vcu0_vs1;
      v0_vd_q     <= vcu0_vd;
      v0_imm_q    <= vcu0_imm;
      v0_scalar_q <= vcu0_scalar;

      v1_valid_q  <= vcu1_valid;
      v1_op_q     <= vcu1_op;
      v1_vs0_q    <= vcu1_vs0;
      v1_vs1_q    <= vcu1_vs1;
      v1_vd_q     <= vcu1_vd;
      v1_imm_q    <= vcu1_imm;
      v1_scalar_q <= vcu1_scalar;

      v2_valid_q  <= vcu2_valid;
      v2_op_q     <= vcu2_op;
      v2_vs0_q    <= vcu2_vs0;
      v2_vs1_q    <= vcu2_vs1;
      v2_vd_q     <= vcu2_vd;
      v2_imm_q    <= vcu2_imm;
      v2_scalar_q <= vcu2_scalar;

      scu_valid_q    <= scu_start;
      special_smax_q <= special_smax;
      scu_op_q       <= scu_op;
      scu_ss0_q      <= scu_ss0;
      scu_ss1_q      <= scu_ss1;
      scu_sd_q       <= scu_sd;
      scu_shamt_q    <= scu_shamt;
      lane_mask_q    <= lane_mask;
    end
  end

  assign mmem_base  = lsu_addr_q[MMEM_AW-1:0];
  assign nmem_rbase = lsu_addr_q[NMEM_AW-1:0];
  assign nmem_wbase = lsu_addr_q[NMEM_AW-1:0];
  assign mib_rbase  = lsu_addr_q[MIB_AW-1:0];
  assign mib_base   = lsu_addr_q[MIB_AW-1:0];

  // ------------------------------------------------------------------
  // VRF
  // ------------------------------------------------------------------
  logic [VRWIDTH-1:0] vrf_rdata [0:7];
  logic [VRWIDTH-1:0] vrf_wdata [0:3];
  logic [VRF_AW-1:0] vrf_waddr [0:3];
  logic [3:0] vrf_wen;

  vrf u_vrf (
    .clk(clk),
    .raddr0(v0_vs0_q), .raddr1(v0_vs1_q),
    .raddr2(v1_vs0_q), .raddr3(v1_vs1_q),
    .raddr4(v2_vs0_q), .raddr5(v2_vs1_q),
    .raddr6(lsu_reg_q), .raddr7('0),
    .rdata0(vrf_rdata[0]), .rdata1(vrf_rdata[1]),
    .rdata2(vrf_rdata[2]), .rdata3(vrf_rdata[3]),
    .rdata4(vrf_rdata[4]), .rdata5(vrf_rdata[5]),
    .rdata6(vrf_rdata[6]), .rdata7(vrf_rdata[7]),
    .wen0(vrf_wen[0]), .waddr0(vrf_waddr[0]), .wdata0(vrf_wdata[0]),
    .wen1(vrf_wen[1]), .waddr1(vrf_waddr[1]), .wdata1(vrf_wdata[1]),
    .wen2(vrf_wen[2]), .waddr2(vrf_waddr[2]), .wdata2(vrf_wdata[2]),
    .wen3(vrf_wen[3]), .waddr3(vrf_waddr[3]), .wdata3(vrf_wdata[3])
  );

  logic signed [ELEM_W-1:0] v0_s0 [LANES], v0_s1 [LANES];
  logic signed [ELEM_W-1:0] v1_s0 [LANES], v1_s1 [LANES];
  logic signed [ELEM_W-1:0] v2_s0 [LANES], v2_s1 [LANES];

  always_comb begin
    for (int i = 0; i < LANES; i++) begin
      v0_s0[i] = vrf_rdata[0][i*ELEM_W +: ELEM_W];
      v0_s1[i] = vrf_rdata[1][i*ELEM_W +: ELEM_W];
      v1_s0[i] = vrf_rdata[2][i*ELEM_W +: ELEM_W];
      v1_s1[i] = vrf_rdata[3][i*ELEM_W +: ELEM_W];
      v2_s0[i] = vrf_rdata[4][i*ELEM_W +: ELEM_W];
      v2_s1[i] = vrf_rdata[5][i*ELEM_W +: ELEM_W];
    end
  end

  // ------------------------------------------------------------------
  // SRF replicas provide the read bandwidth without modifying srf.sv.
  // All replicas receive the same write.
  // ------------------------------------------------------------------
  logic srf_wen;
  logic [SRF_AW-1:0] srf_waddr;
  logic signed [SREG_W-1:0] srf_wdata;

  logic [SRF_AW-1:0] v0_scalar_idx, v1_scalar_idx, v2_scalar_idx;
  logic v0_src0_scalar, v0_src1_scalar, v0_dst_scalar;
  logic v1_src0_scalar, v1_src1_scalar, v1_dst_scalar;
  logic v2_src0_scalar, v2_src1_scalar, v2_dst_scalar;

  always_comb begin
    v0_src0_scalar = v0_scalar_q && (v0_op_q == VCU_VNONLINEAR);
    v0_dst_scalar  = v0_src0_scalar;
    v0_src1_scalar = v0_scalar_q && (v0_op_q != VCU_VNONLINEAR);
    v1_src0_scalar = v1_scalar_q && (v1_op_q == VCU_VNONLINEAR);
    v1_dst_scalar  = v1_src0_scalar;
    v1_src1_scalar = v1_scalar_q && (v1_op_q != VCU_VNONLINEAR);
    v2_src0_scalar = v2_scalar_q && (v2_op_q == VCU_VNONLINEAR);
    v2_dst_scalar  = v2_src0_scalar;
    v2_src1_scalar = v2_scalar_q && (v2_op_q != VCU_VNONLINEAR);

    v0_scalar_idx = v0_src0_scalar ? v0_vs0_q[SRF_AW-1:0]
                                   : v0_vs1_q[SRF_AW-1:0];
    v1_scalar_idx = v1_src0_scalar ? v1_vs0_q[SRF_AW-1:0]
                                   : v1_vs1_q[SRF_AW-1:0];
    v2_scalar_idx = v2_src0_scalar ? v2_vs0_q[SRF_AW-1:0]
                                   : v2_vs1_q[SRF_AW-1:0];
  end

  logic signed [SREG_W-1:0] srf0_r0, srf0_r1;
  logic signed [SREG_W-1:0] srf1_r0, srf1_r1;
  logic signed [SREG_W-1:0] srf2_r0, srf2_r1;

  srf u_srf0 (
    .clk(clk), .rst_n(rst_n),
    .raddr0(v0_scalar_idx), .rdata0(srf0_r0),
    .raddr1(v1_scalar_idx), .rdata1(srf0_r1),
    .wen(srf_wen), .waddr(srf_waddr), .wdata(srf_wdata)
  );
  srf u_srf1 (
    .clk(clk), .rst_n(rst_n),
    .raddr0(v2_scalar_idx), .rdata0(srf1_r0),
    .raddr1(scu_ss0_q), .rdata1(srf1_r1),
    .wen(srf_wen), .waddr(srf_waddr), .wdata(srf_wdata)
  );
  srf u_srf2 (
    .clk(clk), .rst_n(rst_n),
    .raddr0(scu_ss1_q), .rdata0(srf2_r0),
    .raddr1('0), .rdata1(srf2_r1),
    .wen(srf_wen), .waddr(srf_waddr), .wdata(srf_wdata)
  );

  // ------------------------------------------------------------------
  // Bundle executor state
  // ------------------------------------------------------------------
  typedef enum logic [3:0] {
    BX_IDLE,
    BX_LOAD,
    BX_V0_ISSUE,
    BX_V0_WAIT,
    BX_V1_ISSUE,
    BX_V1_WAIT,
    BX_V2_ISSUE,
    BX_V2_WAIT,
    BX_SCU_START,
    BX_SCU_WAIT,
    BX_STORE,
    BX_FINISH
  } bundle_state_e;

  bundle_state_e bx_state_q;
  bundle_state_e after_load, after_v0, after_v1, after_v2, after_scu;

  always_comb begin
    after_load = v0_valid_q ? BX_V0_ISSUE
               : v1_valid_q ? BX_V1_ISSUE
               : v2_valid_q ? BX_V2_ISSUE
               : scu_valid_q ? BX_SCU_START
               : (lsu_valid_q && lsu_store_q) ? BX_STORE : BX_FINISH;
    after_v0   = v1_valid_q ? BX_V1_ISSUE
               : v2_valid_q ? BX_V2_ISSUE
               : scu_valid_q ? BX_SCU_START
               : (lsu_valid_q && lsu_store_q) ? BX_STORE : BX_FINISH;
    after_v1   = v2_valid_q ? BX_V2_ISSUE
               : scu_valid_q ? BX_SCU_START
               : (lsu_valid_q && lsu_store_q) ? BX_STORE : BX_FINISH;
    after_v2   = scu_valid_q ? BX_SCU_START
               : (lsu_valid_q && lsu_store_q) ? BX_STORE : BX_FINISH;
    after_scu  = (lsu_valid_q && lsu_store_q) ? BX_STORE : BX_FINISH;
  end

  assign bundle_ready = (bx_state_q == BX_IDLE);
  assign bundle_fire  = bundle_issue && bundle_ready;

  // ------------------------------------------------------------------
  // Three VCU slot instances. Each VCU retains the existing ALU,
  // multiplier, shifter, reduction, permutation, and PWL datapaths.
  // ------------------------------------------------------------------
  logic signed [ELEM_W-1:0] vcu0_vd_data [LANES];
  logic signed [ELEM_W-1:0] vcu1_vd_data [LANES];
  logic signed [ELEM_W-1:0] vcu2_vd_data [LANES];
  logic vcu0_vd_valid, vcu1_vd_valid, vcu2_vd_valid;
  logic signed [SREG_W-1:0] vcu0_srf_wdata, vcu1_srf_wdata, vcu2_srf_wdata;
  logic vcu0_srf_we, vcu1_srf_we, vcu2_srf_we;

  handshake_if #(.DATA_WIDTH(VRWIDTH)) pwl_x0 (.clk(clk), .rst_n(rst_n));
  handshake_if #(.DATA_WIDTH(VRWIDTH)) pwl_y0 (.clk(clk), .rst_n(rst_n));
  handshake_if #(.DATA_WIDTH(VRWIDTH)) pwl_x1 (.clk(clk), .rst_n(rst_n));
  handshake_if #(.DATA_WIDTH(VRWIDTH)) pwl_y1 (.clk(clk), .rst_n(rst_n));
  handshake_if #(.DATA_WIDTH(VRWIDTH)) pwl_x2 (.clk(clk), .rst_n(rst_n));
  handshake_if #(.DATA_WIDTH(VRWIDTH)) pwl_y2 (.clk(clk), .rst_n(rst_n));

  vcu #(.W(ELEM_W), .LANES(LANES), .GELU_FILE(GELU_FILE),
        .EXP_FILE(EXP_FILE), .RSQRT_FILE(RSQRT_FILE)) u_vcu0 (
    .clk(clk), .rst_n(rst_n),
    .in_valid(bx_state_q == BX_V0_ISSUE),
    .vcu_op(v0_op_q), .imm(v0_imm_q),
    .src0_is_scalar(v0_src0_scalar),
    .src1_is_scalar(v0_src1_scalar),
    .dst_is_scalar(v0_dst_scalar), .lane_mask(lane_mask_q),
    .vs0_data(v0_s0), .vs1_data(v0_s1),
    .scalar0_data(srf0_r0), .scalar1_data(srf0_r0),
    .vd_data(vcu0_vd_data), .vd_valid(vcu0_vd_valid),
    .srf_wdata(vcu0_srf_wdata), .srf_we(vcu0_srf_we),
    .pwl_x_if(pwl_x0.producer), .pwl_y_if(pwl_y0.consumer)
  );

  vcu #(.W(ELEM_W), .LANES(LANES), .GELU_FILE(GELU_FILE),
        .EXP_FILE(EXP_FILE), .RSQRT_FILE(RSQRT_FILE)) u_vcu1 (
    .clk(clk), .rst_n(rst_n),
    .in_valid(bx_state_q == BX_V1_ISSUE),
    .vcu_op(v1_op_q), .imm(v1_imm_q),
    .src0_is_scalar(v1_src0_scalar),
    .src1_is_scalar(v1_src1_scalar),
    .dst_is_scalar(v1_dst_scalar), .lane_mask(lane_mask_q),
    .vs0_data(v1_s0), .vs1_data(v1_s1),
    .scalar0_data(srf0_r1), .scalar1_data(srf0_r1),
    .vd_data(vcu1_vd_data), .vd_valid(vcu1_vd_valid),
    .srf_wdata(vcu1_srf_wdata), .srf_we(vcu1_srf_we),
    .pwl_x_if(pwl_x1.producer), .pwl_y_if(pwl_y1.consumer)
  );

  vcu #(.W(ELEM_W), .LANES(LANES), .GELU_FILE(GELU_FILE),
        .EXP_FILE(EXP_FILE), .RSQRT_FILE(RSQRT_FILE)) u_vcu2 (
    .clk(clk), .rst_n(rst_n),
    .in_valid(bx_state_q == BX_V2_ISSUE),
    .vcu_op(v2_op_q), .imm(v2_imm_q),
    .src0_is_scalar(v2_src0_scalar),
    .src1_is_scalar(v2_src1_scalar),
    .dst_is_scalar(v2_dst_scalar), .lane_mask(lane_mask_q),
    .vs0_data(v2_s0), .vs1_data(v2_s1),
    .scalar0_data(srf1_r0), .scalar1_data(srf1_r0),
    .vd_data(vcu2_vd_data), .vd_valid(vcu2_vd_valid),
    .srf_wdata(vcu2_srf_wdata), .srf_we(vcu2_srf_we),
    .pwl_x_if(pwl_x2.producer), .pwl_y_if(pwl_y2.consumer)
  );

  // ------------------------------------------------------------------
  // Per-lane PWL units for each VCU slot
  // ------------------------------------------------------------------
  logic [ELEM_W-1:0] pwl0_data [LANES], pwl1_data [LANES], pwl2_data [LANES];
  logic [LANES-1:0] pwl0_valid, pwl1_valid, pwl2_valid;

  for (genvar p0 = 0; p0 < LANES; p0++) begin : g_pwl0
    handshake_if #(.DATA_WIDTH(ELEM_W)) xi (.clk(clk), .rst_n(rst_n));
    handshake_if #(.DATA_WIDTH(ELEM_W)) yi (.clk(clk), .rst_n(rst_n));
    assign xi.data  = pwl_x0.data[p0*ELEM_W +: ELEM_W];
    assign xi.valid = pwl_x0.valid;
    assign yi.ready = pwl_y0.ready;
    assign pwl0_data[p0]  = yi.data;
    assign pwl0_valid[p0] = yi.valid;
    pwl_unit #(.GELU_FILE(GELU_FILE), .EXP_FILE(EXP_FILE),
               .RSQRT_FILE(RSQRT_FILE)) u_pwl (
      .fn_sel(nlin_fns_e'(v0_imm_q[1:0])),
      .x_if(xi.consumer), .y_if(yi.producer)
    );
  end
  always_comb begin
    pwl_y0.data = '0;
    for (int i = 0; i < LANES; i++)
      pwl_y0.data[i*ELEM_W +: ELEM_W] = pwl0_data[i];
  end
  assign pwl_x0.ready = 1'b1;
  assign pwl_y0.valid = &pwl0_valid;

  for (genvar p1 = 0; p1 < LANES; p1++) begin : g_pwl1
    handshake_if #(.DATA_WIDTH(ELEM_W)) xi (.clk(clk), .rst_n(rst_n));
    handshake_if #(.DATA_WIDTH(ELEM_W)) yi (.clk(clk), .rst_n(rst_n));
    assign xi.data  = pwl_x1.data[p1*ELEM_W +: ELEM_W];
    assign xi.valid = pwl_x1.valid;
    assign yi.ready = pwl_y1.ready;
    assign pwl1_data[p1]  = yi.data;
    assign pwl1_valid[p1] = yi.valid;
    pwl_unit #(.GELU_FILE(GELU_FILE), .EXP_FILE(EXP_FILE),
               .RSQRT_FILE(RSQRT_FILE)) u_pwl (
      .fn_sel(nlin_fns_e'(v1_imm_q[1:0])),
      .x_if(xi.consumer), .y_if(yi.producer)
    );
  end
  always_comb begin
    pwl_y1.data = '0;
    for (int i = 0; i < LANES; i++)
      pwl_y1.data[i*ELEM_W +: ELEM_W] = pwl1_data[i];
  end
  assign pwl_x1.ready = 1'b1;
  assign pwl_y1.valid = &pwl1_valid;

  for (genvar p2 = 0; p2 < LANES; p2++) begin : g_pwl2
    handshake_if #(.DATA_WIDTH(ELEM_W)) xi (.clk(clk), .rst_n(rst_n));
    handshake_if #(.DATA_WIDTH(ELEM_W)) yi (.clk(clk), .rst_n(rst_n));
    assign xi.data  = pwl_x2.data[p2*ELEM_W +: ELEM_W];
    assign xi.valid = pwl_x2.valid;
    assign yi.ready = pwl_y2.ready;
    assign pwl2_data[p2]  = yi.data;
    assign pwl2_valid[p2] = yi.valid;
    pwl_unit #(.GELU_FILE(GELU_FILE), .EXP_FILE(EXP_FILE),
               .RSQRT_FILE(RSQRT_FILE)) u_pwl (
      .fn_sel(nlin_fns_e'(v2_imm_q[1:0])),
      .x_if(xi.consumer), .y_if(yi.producer)
    );
  end
  always_comb begin
    pwl_y2.data = '0;
    for (int i = 0; i < LANES; i++)
      pwl_y2.data[i*ELEM_W +: ELEM_W] = pwl2_data[i];
  end
  assign pwl_x2.ready = 1'b1;
  assign pwl_y2.valid = &pwl2_valid;

  // ------------------------------------------------------------------
  // LSU and memory interfaces
  // ------------------------------------------------------------------
  handshake_if #(.DATA_WIDTH(VRWIDTH)) hs_mmem_lsu (.clk(clk), .rst_n(rst_n));
  handshake_if #(.DATA_WIDTH(VRWIDTH)) hs_nmem_lsu (.clk(clk), .rst_n(rst_n));
  handshake_if #(.DATA_WIDTH(VRWIDTH)) hs_lsu_mib  (.clk(clk), .rst_n(rst_n));
  handshake_if #(.DATA_WIDTH(VRWIDTH)) hs_lsu_nmem (.clk(clk), .rst_n(rst_n));

  always_comb begin
    hs_mmem_lsu.data = '0;
    hs_nmem_lsu.data = '0;
    for (int i = 0; i < LANES; i++) begin
      hs_mmem_lsu.data[i*ELEM_W +: ELEM_W] = mmem_rdata[i];
      hs_nmem_lsu.data[i*ELEM_W +: ELEM_W] = nmem_rdata[i];
    end
  end
  assign hs_mmem_lsu.valid = 1'b1;
  assign hs_nmem_lsu.valid = 1'b1;
  assign hs_lsu_mib.ready  = 1'b1;
  assign hs_lsu_nmem.ready = 1'b1;

  logic lsu_req_ready_int;
  logic [VRWIDTH-1:0] lsu_load_data, lsu_store_data;
  logic lsu_load_valid;
  logic lsu_exec_valid, direct_mib_load;

  assign direct_mib_load = (bx_state_q == BX_LOAD) && (lsu_mem_q == MEM_MIB);
  assign lsu_exec_valid  = ((bx_state_q == BX_LOAD) && !direct_mib_load)
                           || (bx_state_q == BX_STORE);

  always_comb begin
    lsu_store_data = vrf_rdata[6];
    for (int i = 0; i < LANES; i++) begin
      if (!lane_mask_q[i]) begin
        // MIB/NMEM expose whole-vector writes without per-lane enables.
        // Preserve inactive tail lanes instead of overwriting the following
        // row/allocation when dim_n is smaller than LANES (e.g. softmax N=16).
        unique case (lsu_mem_q)
          MEM_NMEM: lsu_store_data[i*ELEM_W +: ELEM_W] = nmem_rdata[i];
          MEM_MIB:  lsu_store_data[i*ELEM_W +: ELEM_W] = mib_rdata[i];
          default:  lsu_store_data[i*ELEM_W +: ELEM_W] = '0;
        endcase
      end
    end
  end

  lsu #(.DATA_W(VRWIDTH)) u_lsu (
    .clk(clk), .rst_n(rst_n),
    .req_valid(lsu_exec_valid), .req_ready(lsu_req_ready_int),
    .req_load(bx_state_q == BX_LOAD),
    .req_store(bx_state_q == BX_STORE),
    .mem_sel(lsu_mem_q), .store_data(lsu_store_data),
    .load_data(lsu_load_data), .load_valid(lsu_load_valid),
    .load_ready(1'b1),
    .mmem_to_lsu_if(hs_mmem_lsu.consumer),
    .nmem_to_lsu_if(hs_nmem_lsu.consumer),
    .lsu_to_mib_if(hs_lsu_mib.producer),
    .lsu_to_nmem_if(hs_lsu_nmem.producer)
  );

  logic [VRWIDTH-1:0] mib_load_data;
  always_comb begin
    mib_load_data = '0;
    for (int i = 0; i < LANES; i++)
      mib_load_data[i*ELEM_W +: ELEM_W] = mib_rdata[i];
  end

  assign nmem_we = (bx_state_q == BX_STORE) && hs_lsu_nmem.valid;
  assign mib_we  = (bx_state_q == BX_STORE) && hs_lsu_mib.valid;

  always_comb begin
    for (int i = 0; i < LANES; i++) begin
      nmem_wdata[i] = hs_lsu_nmem.data[i*ELEM_W +: ELEM_W];
      mib_wdata[i]  = hs_lsu_mib.data[i*ELEM_W +: ELEM_W];
    end
  end

  // ------------------------------------------------------------------
  // SCU
  // ------------------------------------------------------------------
  logic signed [SREG_W-1:0] scu_out;
  logic scu_busy, scu_done;
  logic real_scu_start;

  assign real_scu_start = (bx_state_q == BX_SCU_START) && !special_smax_q;

  scu u_scu (
    .clk(clk), .rst_n(rst_n), .start(real_scu_start),
    .op(scu_op_q), .a(srf1_r1), .b(srf2_r0),
    .shamt(scu_shamt_q), .out(scu_out),
    .busy(scu_busy), .done(scu_done)
  );

  logic signed [SREG_W-1:0] smax_value;
  assign smax_value = ($signed(srf1_r1) > $signed(srf2_r0))
                      ? srf1_r1 : srf2_r0;

  // ------------------------------------------------------------------
  // Writeback arbitration. The executor serializes the VCU slots, so
  // only one normal VRF/SRF write is active at a time.
  // ------------------------------------------------------------------
  logic load_complete;
  logic [VRWIDTH-1:0] load_write_data;

  assign load_complete = (bx_state_q == BX_LOAD)
                         && (direct_mib_load || lsu_req_ready_int);
  assign load_write_data = direct_mib_load ? mib_load_data : lsu_load_data;

  always_comb begin
    for (int p = 0; p < 4; p++) begin
      vrf_wen[p]   = 1'b0;
      vrf_waddr[p] = '0;
      vrf_wdata[p] = '0;
    end

    if (load_complete && (direct_mib_load || lsu_load_valid)) begin
      vrf_wen[0]   = 1'b1;
      vrf_waddr[0] = lsu_reg_q[VRF_AW-1:0];
      vrf_wdata[0] = load_write_data;
    end else if ((bx_state_q == BX_V0_WAIT) && vcu0_vd_valid) begin
      vrf_wen[0]   = 1'b1;
      vrf_waddr[0] = v0_vd_q[VRF_AW-1:0];
      for (int i = 0; i < LANES; i++)
        vrf_wdata[0][i*ELEM_W +: ELEM_W] = vcu0_vd_data[i];
    end else if ((bx_state_q == BX_V1_WAIT) && vcu1_vd_valid) begin
      vrf_wen[0]   = 1'b1;
      vrf_waddr[0] = v1_vd_q[VRF_AW-1:0];
      for (int i = 0; i < LANES; i++)
        vrf_wdata[0][i*ELEM_W +: ELEM_W] = vcu1_vd_data[i];
    end else if ((bx_state_q == BX_V2_WAIT) && vcu2_vd_valid) begin
      vrf_wen[0]   = 1'b1;
      vrf_waddr[0] = v2_vd_q[VRF_AW-1:0];
      for (int i = 0; i < LANES; i++)
        vrf_wdata[0][i*ELEM_W +: ELEM_W] = vcu2_vd_data[i];
    end
  end

  always_comb begin
    srf_wen   = 1'b0;
    srf_waddr = '0;
    srf_wdata = '0;

    if (scalar_init_valid) begin
      srf_wen   = 1'b1;
      srf_waddr = scalar_init_addr;
      srf_wdata = scalar_init_data;
    end else if ((bx_state_q == BX_V0_WAIT) && vcu0_srf_we) begin
      srf_wen   = 1'b1;
      srf_waddr = v0_vd_q[SRF_AW-1:0];
      srf_wdata = vcu0_srf_wdata;
    end else if ((bx_state_q == BX_V1_WAIT) && vcu1_srf_we) begin
      srf_wen   = 1'b1;
      srf_waddr = v1_vd_q[SRF_AW-1:0];
      srf_wdata = vcu1_srf_wdata;
    end else if ((bx_state_q == BX_V2_WAIT) && vcu2_srf_we) begin
      srf_wen   = 1'b1;
      srf_waddr = v2_vd_q[SRF_AW-1:0];
      srf_wdata = vcu2_srf_wdata;
    end else if ((bx_state_q == BX_SCU_START) && special_smax_q) begin
      srf_wen   = 1'b1;
      srf_waddr = scu_sd_q;
      srf_wdata = smax_value;
    end else if ((bx_state_q == BX_SCU_WAIT) && scu_done) begin
      srf_wen   = 1'b1;
      srf_waddr = scu_sd_q;
      srf_wdata = scu_out;
    end
  end

  // ------------------------------------------------------------------
  // Bundle execution sequencing
  // ------------------------------------------------------------------
  logic v0_complete, v1_complete, v2_complete;
  assign v0_complete = vcu0_vd_valid || vcu0_srf_we;
  assign v1_complete = vcu1_vd_valid || vcu1_srf_we;
  assign v2_complete = vcu2_vd_valid || vcu2_srf_we;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      bx_state_q  <= BX_IDLE;
      bundle_done <= 1'b0;
    end else begin
      bundle_done <= 1'b0;

      unique case (bx_state_q)
        BX_IDLE: begin
          if (bundle_fire) begin
            if (lsu_req_valid && lsu_req_load)
              bx_state_q <= BX_LOAD;
            else if (vcu0_valid)
              bx_state_q <= BX_V0_ISSUE;
            else if (vcu1_valid)
              bx_state_q <= BX_V1_ISSUE;
            else if (vcu2_valid)
              bx_state_q <= BX_V2_ISSUE;
            else if (scu_start)
              bx_state_q <= BX_SCU_START;
            else if (lsu_req_valid && lsu_req_store)
              bx_state_q <= BX_STORE;
            else
              bx_state_q <= BX_FINISH;
          end
        end

        BX_LOAD: begin
          if (load_complete)
            bx_state_q <= after_load;
        end

        BX_V0_ISSUE: bx_state_q <= BX_V0_WAIT;
        BX_V0_WAIT: begin
          if (v0_complete) bx_state_q <= after_v0;
        end

        BX_V1_ISSUE: bx_state_q <= BX_V1_WAIT;
        BX_V1_WAIT: begin
          if (v1_complete) bx_state_q <= after_v1;
        end

        BX_V2_ISSUE: bx_state_q <= BX_V2_WAIT;
        BX_V2_WAIT: begin
          if (v2_complete) bx_state_q <= after_v2;
        end

        BX_SCU_START: begin
          if (special_smax_q)
            bx_state_q <= after_scu;
          else if (!scu_busy)
            bx_state_q <= BX_SCU_WAIT;
        end

        BX_SCU_WAIT: begin
          if (scu_done) bx_state_q <= after_scu;
        end

        BX_STORE: begin
          if (lsu_req_ready_int) bx_state_q <= BX_FINISH;
        end

        BX_FINISH: begin
          bundle_done <= 1'b1;
          bx_state_q  <= BX_IDLE;
        end

        default: bx_state_q <= BX_IDLE;
      endcase
    end
  end

  logic _unused;
  assign _unused = ^{active_op, current_upc, dim_m_q, scu_busy, srf2_r1};

endmodule
