// =====================================================================
// File:        rtl/top/npe_top.sv
// Owner:       zsaghir
// Purpose:     Complete NPE top-level for the in-order v1 implementation:
//              ICU + MRU/MWU + external memory + MIB/MMU/MMEM + NVU/NMEM.
// Depends on:  npe_pkg.sv, icu.sv, mru.sv, mwu.sv, ext_mem_model.sv,
//              mib.sv, mmu_top.sv, mmem.sv, nvu_top.sv, nmem.sv,
//              data_permute.sv, arbiter.sv
// Integration: DUT for testing/e2e/test_encoder.py
// =====================================================================

module npe_top
  import npe_pkg::*;
#(
    parameter string PROG_FILE  = "",
    parameter string EXT_INIT   = "",
    parameter string MPROG_FILE = "",
    parameter string GELU_FILE  = "",
    parameter string EXP_FILE   = "",
    parameter string RSQRT_FILE = "",
    // Retained for compatibility with older build scripts. The current NVU
    // has GELU/EXP/RSQRT tables only, so AUX_FILE is intentionally unused.
    parameter string AUX_FILE   = ""
) (
    input  logic                     clk,
    input  logic                     rst_n,
    input  logic                     start,
    output logic                     halted,
    output logic [31:0]              instr_count,

    // Testbench/debug read ports.
    input  logic [EXT_AW-1:0]        ext_dbg_addr,
    output logic signed [ELEM_W-1:0] ext_dbg_data,
    input  logic [MMEM_AW-1:0]       mmem_dbg_addr,
    output logic signed [ELEM_W-1:0] mmem_dbg_data,
    input  logic [NMEM_AW-1:0]       nmem_dbg_addr,
    output logic signed [ELEM_W-1:0] nmem_dbg_data
);

    localparam int MRU_BEATS_PER_VECTOR = LANES / BUS_ELEMS;
    localparam int MRU_BEAT_W = (MRU_BEATS_PER_VECTOR <= 1)
                              ? 1 : $clog2(MRU_BEATS_PER_VECTOR);

    // The existing MRU presents an external-memory BUS_ELEMS-wide stream,
    // whereas the existing NMEM exposes a LANES-wide write port. The adapter
    // below collects BUS_ELEMS beats into one complete NMEM vector. MIB writes
    // do not need this adapter because MIB already has a BUS_ELEMS write port.
    initial begin
        if ((LANES % BUS_ELEMS) != 0)
            $fatal(1, "npe_top: LANES must be an integer multiple of BUS_ELEMS");
        if (LANES > (MACS_PER_PE * NUM_PE))
            $fatal(1, "npe_top: MIB grid view is too narrow for one NVU vector");
    end

    // ==================================================================
    // ICU command interfaces
    // ==================================================================
    logic                     mru_valid;
    logic                     mru_ready;
    logic                     mru_done;
    logic [EXT_AW-1:0]        mru_src;
    logic [29:0]              mru_dst;
    logic [1:0]               mru_dst_mem;
    logic [31:0]              mru_count;

    logic                     mwu_valid;
    logic                     mwu_ready;
    logic                     mwu_done;
    logic [29:0]              mwu_src;
    logic [EXT_AW-1:0]        mwu_dst;
    logic [31:0]              mwu_count;

    logic                     mmu_valid;
    logic                     mmu_ready;
    logic                     mmu_done;
    logic [29:0]              mmu_s0;
    logic [29:0]              mmu_s1;
    logic [29:0]              mmu_dst;
    logic [31:0]              mmu_m;
    logic [31:0]              mmu_n;
    logic [31:0]              mmu_k;
    logic [31:0]              mmu_imm;
    logic [7:0]               mmu_flags;

    logic                     nvu_valid;
    logic                     nvu_ready;
    logic                     nvu_done;
    logic [5:0]               nvu_op;
    logic [7:0]               nvu_flags;
    logic [1:0]               nvu_dst_mem;
    logic [29:0]              nvu_dst;
    logic [1:0]               nvu_s0_mem;
    logic [29:0]              nvu_s0;
    logic [1:0]               nvu_s1_mem;
    logic [29:0]              nvu_s1;
    logic [31:0]              nvu_m;
    logic [31:0]              nvu_n;
    logic [31:0]              nvu_imm;

    icu #(
        .PROG_FILE(PROG_FILE)
    ) u_icu (
        .clk          (clk),
        .rst_n        (rst_n),
        .start        (start),
        .halted       (halted),
        .instr_count  (instr_count),

        .mru_valid    (mru_valid),
        .mru_ready    (mru_ready),
        .mru_src      (mru_src),
        .mru_dst      (mru_dst),
        .mru_dst_mem  (mru_dst_mem),
        .mru_count    (mru_count),
        .mru_done     (mru_done),

        .mwu_valid    (mwu_valid),
        .mwu_ready    (mwu_ready),
        .mwu_src      (mwu_src),
        .mwu_dst      (mwu_dst),
        .mwu_count    (mwu_count),
        .mwu_done     (mwu_done),

        .mmu_valid    (mmu_valid),
        .mmu_ready    (mmu_ready),
        .mmu_s0       (mmu_s0),
        .mmu_s1       (mmu_s1),
        .mmu_dst      (mmu_dst),
        .mmu_m        (mmu_m),
        .mmu_n        (mmu_n),
        .mmu_k        (mmu_k),
        .mmu_imm      (mmu_imm),
        .mmu_flags    (mmu_flags),
        .mmu_done     (mmu_done),

        .nvu_valid    (nvu_valid),
        .nvu_ready    (nvu_ready),
        .nvu_op       (nvu_op),
        .nvu_flags    (nvu_flags),
        .nvu_dst_mem  (nvu_dst_mem),
        .nvu_dst      (nvu_dst),
        .nvu_s0_mem   (nvu_s0_mem),
        .nvu_s0       (nvu_s0),
        .nvu_s1_mem   (nvu_s1_mem),
        .nvu_s1       (nvu_s1),
        .nvu_m        (nvu_m),
        .nvu_n        (nvu_n),
        .nvu_imm      (nvu_imm),
        .nvu_done     (nvu_done)
    );

    // ==================================================================
    // External-memory model
    // ==================================================================
    logic [EXT_AW-1:0]        ext_rd_base;
    logic signed [ELEM_W-1:0] ext_rd_data [BUS_ELEMS];
    logic                     ext_we;
    logic [EXT_AW-1:0]        ext_wr_base;
    logic [BUS_ELEMS-1:0]     ext_lane_en;
    logic signed [ELEM_W-1:0] ext_wdata [BUS_ELEMS];

    ext_mem_model #(
        .INIT_FILE(EXT_INIT)
    ) u_ext_mem (
        .clk         (clk),
        .rd_base     (ext_rd_base),
        .rd_data     (ext_rd_data),
        .wr_en       (ext_we),
        .wr_base     (ext_wr_base),
        .wr_lane_en  (ext_lane_en),
        .wr_data     (ext_wdata),
        .dbg_addr    (ext_dbg_addr),
        .dbg_data    (ext_dbg_data)
    );

    // ==================================================================
    // MRU: EXT -> MIB/NMEM
    // ==================================================================
    logic                     mru_mib_we;
    logic [MIB_AW-1:0]        mru_mib_base;
    logic [BUS_ELEMS-1:0]     mru_mib_lane_en;
    logic signed [ELEM_W-1:0] mru_mib_wdata [BUS_ELEMS];

    // Legacy MRU NMEM outputs are intentionally not connected directly to
    // NMEM because they widen one 8-element beat to a 32-element vector by
    // zero filling. The adapter below performs the correct beat aggregation.
    logic                     mru_nmem_we_legacy;
    logic [NMEM_AW-1:0]       mru_nmem_base_legacy;
    logic signed [ELEM_W-1:0] mru_nmem_wdata_legacy [LANES];

    mru u_mru (
        .clk           (clk),
        .rst_n         (rst_n),
        .cmd_valid     (mru_valid),
        .cmd_ready     (mru_ready),
        .src_addr      (mru_src),
        .dst_addr      (mru_dst),
        .dst_mem       (mru_dst_mem),
        .count         (mru_count),
        .done          (mru_done),
        .ext_rd_base   (ext_rd_base),
        .ext_rd_data   (ext_rd_data),
        .mib_we        (mru_mib_we),
        .mib_base      (mru_mib_base),
        .mib_lane_en   (mru_mib_lane_en),
        .mib_wdata     (mru_mib_wdata),
        .nmem_we       (mru_nmem_we_legacy),
        .nmem_base     (mru_nmem_base_legacy),
        .nmem_wdata    (mru_nmem_wdata_legacy)
    );

    // ==================================================================
    // NVU command and memory ports
    // ==================================================================
    logic [MMEM_AW-1:0]       nvu_mmem_base;
    logic signed [ELEM_W-1:0] nvu_mmem_rdata [LANES];

    logic [NMEM_AW-1:0]       nvu_nmem_rbase;
    logic signed [ELEM_W-1:0] nvu_nmem_rdata [LANES];
    logic                     nvu_nmem_we;
    logic [NMEM_AW-1:0]       nvu_nmem_wbase;
    logic signed [ELEM_W-1:0] nvu_nmem_wdata [LANES];

    logic [MIB_AW-1:0]        nvu_mib_rbase;
    logic signed [ELEM_W-1:0] nvu_mib_rdata [LANES];
    logic                     nvu_mib_we;
    logic [MIB_AW-1:0]        nvu_mib_base;
    logic signed [ELEM_W-1:0] nvu_mib_wdata [LANES];

    nvu_top #(
        .MPROG_FILE(MPROG_FILE),
        .GELU_FILE (GELU_FILE),
        .EXP_FILE  (EXP_FILE),
        .RSQRT_FILE(RSQRT_FILE)
    ) u_nvu (
        .clk         (clk),
        .rst_n       (rst_n),
        .cmd_valid   (nvu_valid),
        .cmd_ready   (nvu_ready),
        .op          (nvu_op),
        .flags       (nvu_flags),
        .dst_mem     (nvu_dst_mem),
        .dst_addr    (nvu_dst),
        .s0_mem      (nvu_s0_mem),
        .s0_addr     (nvu_s0),
        .s1_mem      (nvu_s1_mem),
        .s1_addr     (nvu_s1),
        .dim_m       (nvu_m),
        .dim_n       (nvu_n),
        .imm         (nvu_imm),
        .done        (nvu_done),
        .mmem_base   (nvu_mmem_base),
        .mmem_rdata  (nvu_mmem_rdata),
        .nmem_rbase  (nvu_nmem_rbase),
        .nmem_rdata  (nvu_nmem_rdata),
        .nmem_we     (nvu_nmem_we),
        .nmem_wbase  (nvu_nmem_wbase),
        .nmem_wdata  (nvu_nmem_wdata),
        .mib_rbase   (nvu_mib_rbase),
        .mib_rdata   (nvu_mib_rdata),
        .mib_we      (nvu_mib_we),
        .mib_base    (nvu_mib_base),
        .mib_wdata   (nvu_mib_wdata)
    );

    // ==================================================================
    // MMU and shared MIB read views
    // ==================================================================
    logic [MIB_AW-1:0]        mmu_mib_a_base;
    logic signed [ELEM_W-1:0] mmu_mib_a_data [MACS_PER_PE];
    logic [MIB_AW-1:0]        mmu_mib_g_base;
    logic [MIB_AW-1:0]        mmu_mib_g_stride_i;
    logic [MIB_AW-1:0]        mmu_mib_g_stride_p;
    logic signed [ELEM_W-1:0] mmu_mib_g_data [MACS_PER_PE][NUM_PE];
    logic [MIB_AW-1:0]        mmu_mib_bias_base;
    logic signed [ELEM_W-1:0] mmu_mib_bias_data [NUM_PE];

    logic [MMEM_AW-1:0]       mmu_mmem_acc_base;
    logic signed [ELEM_W-1:0] mmu_mmem_acc_data [NUM_PE];
    logic                     mmu_mmem_we;
    logic [MMEM_AW-1:0]       mmu_mmem_wbase;
    logic signed [ELEM_W-1:0] mmu_mmem_wdata [NUM_PE];

    mmu_top u_mmu (
        .clk               (clk),
        .rst_n             (rst_n),
        .cmd_valid         (mmu_valid),
        .cmd_ready         (mmu_ready),
        .s0_addr           (mmu_s0),
        .s1_addr           (mmu_s1),
        .dst_addr          (mmu_dst),
        .dim_m             (mmu_m),
        .dim_n             (mmu_n),
        .dim_k             (mmu_k),
        .flags             (mmu_flags),
        .imm               (mmu_imm),
        .done              (mmu_done),
        .mib_a_base        (mmu_mib_a_base),
        .mib_a_data        (mmu_mib_a_data),
        .mib_g_base        (mmu_mib_g_base),
        .mib_g_stride_i    (mmu_mib_g_stride_i),
        .mib_g_stride_p    (mmu_mib_g_stride_p),
        .mib_g_data        (mmu_mib_g_data),
        .mib_bias_base     (mmu_mib_bias_base),
        .mib_bias_data     (mmu_mib_bias_data),
        .mmem_acc_base     (mmu_mmem_acc_base),
        .mmem_acc_data     (mmu_mmem_acc_data),
        .mmem_we           (mmu_mmem_we),
        .mmem_wbase        (mmu_mmem_wbase),
        .mmem_wdata        (mmu_mmem_wdata)
    );

    // The current MIB module has no dedicated NVU vector read port. During an
    // NVU instruction the MMU is idle, so its grid view is safely repurposed as
    // a contiguous vector read: address = base + i + p*MACS_PER_PE.
    logic                    nvu_owns_mib_grid;
    logic [MIB_AW-1:0]       mib_g_base_mux;
    logic [MIB_AW-1:0]       mib_g_stride_i_mux;
    logic [MIB_AW-1:0]       mib_g_stride_p_mux;

    assign nvu_owns_mib_grid = nvu_valid || !nvu_ready;

    always_comb begin
        if (nvu_owns_mib_grid) begin
            mib_g_base_mux     = nvu_mib_rbase;
            mib_g_stride_i_mux = MIB_AW'(1);
            mib_g_stride_p_mux = MIB_AW'(MACS_PER_PE);
        end else begin
            mib_g_base_mux     = mmu_mib_g_base;
            mib_g_stride_i_mux = mmu_mib_g_stride_i;
            mib_g_stride_p_mux = mmu_mib_g_stride_p;
        end
    end

    always_comb begin
        for (int lane = 0; lane < LANES; lane++) begin
            nvu_mib_rdata[lane] =
                mmu_mib_g_data[lane % MACS_PER_PE][lane / MACS_PER_PE];
        end
    end

    mib u_mib (
        .clk          (clk),
        .bus_we       (mru_mib_we),
        .bus_base     (mru_mib_base),
        .bus_lane_en  (mru_mib_lane_en),
        .bus_wdata    (mru_mib_wdata),
        .lsu_we       (nvu_mib_we),
        .lsu_base     (nvu_mib_base),
        .lsu_wdata    (nvu_mib_wdata),
        .a_base       (mmu_mib_a_base),
        .a_data       (mmu_mib_a_data),
        .g_base       (mib_g_base_mux),
        .g_stride_i   (mib_g_stride_i_mux),
        .g_stride_p   (mib_g_stride_p_mux),
        .g_data       (mmu_mib_g_data),
        .bias_base    (mmu_mib_bias_base),
        .bias_data    (mmu_mib_bias_data),
        .dbg_addr     ('0),
        .dbg_data     ()
    );

    // ==================================================================
    // MMEM: MMU destination / NVU source
    // ==================================================================
    mmem u_mmem (
        .clk        (clk),
        .mmu_we     (mmu_mmem_we),
        .mmu_base   (mmu_mmem_wbase),
        .mmu_wdata  (mmu_mmem_wdata),
        .acc_base   (mmu_mmem_acc_base),
        .acc_data   (mmu_mmem_acc_data),
        .lsu_base   (nvu_mmem_base),
        .lsu_rdata  (nvu_mmem_rdata),
        .dbg_addr   (mmem_dbg_addr),
        .dbg_data   (mmem_dbg_data)
    );

    // ==================================================================
    // MRU BUS_ELEMS -> NMEM LANES aggregation
    // ==================================================================
    logic                         mru_nm_active_q;
    logic [31:0]                  mru_nm_remaining_q;
    logic [NMEM_AW-1:0]           mru_nm_vector_base_q;
    logic [MRU_BEAT_W-1:0]        mru_nm_beat_q;
    logic signed [ELEM_W-1:0]     mru_nm_buffer_q [LANES];

    logic                         mru_nm_capture;
    logic                         mru_nm_flush;
    logic signed [ELEM_W-1:0]     mru_nm_write_data [LANES];

    wire mru_accept = mru_valid && mru_ready;

    assign mru_nm_capture = mru_nm_active_q && (mru_nm_remaining_q != 0);
    assign mru_nm_flush = mru_nm_capture &&
                          ((mru_nm_beat_q == MRU_BEAT_W'(MRU_BEATS_PER_VECTOR-1)) ||
                           (mru_nm_remaining_q <= 32'(BUS_ELEMS)));

    // Start with the old NMEM vector so a non-vector-aligned tail LOAD does
    // not overwrite the following allocation. Overlay earlier collected beats
    // and then the current external-memory beat.
    logic signed [ELEM_W-1:0] nmem_lsu_rdata_int [LANES];

    always_comb begin
        for (int lane = 0; lane < LANES; lane++) begin
            mru_nm_write_data[lane] = nmem_lsu_rdata_int[lane];
            if (lane < (int'(mru_nm_beat_q) * BUS_ELEMS))
                mru_nm_write_data[lane] = mru_nm_buffer_q[lane];
        end

        for (int j = 0; j < BUS_ELEMS; j++) begin
            if (32'(j) < mru_nm_remaining_q)
                mru_nm_write_data[(int'(mru_nm_beat_q) * BUS_ELEMS) + j]
                    = ext_rd_data[j];
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mru_nm_active_q      <= 1'b0;
            mru_nm_remaining_q   <= '0;
            mru_nm_vector_base_q <= '0;
            mru_nm_beat_q        <= '0;
            for (int lane = 0; lane < LANES; lane++)
                mru_nm_buffer_q[lane] <= '0;
        end else begin
            if (mru_accept && (mru_dst_mem == MEM_NMEM)) begin
                mru_nm_active_q      <= (mru_count != 0);
                mru_nm_remaining_q   <= mru_count;
                mru_nm_vector_base_q <= NMEM_AW'(mru_dst);
                mru_nm_beat_q        <= '0;
                for (int lane = 0; lane < LANES; lane++)
                    mru_nm_buffer_q[lane] <= '0;
            end else if (mru_nm_capture) begin
                for (int j = 0; j < BUS_ELEMS; j++) begin
                    if (32'(j) < mru_nm_remaining_q)
                        mru_nm_buffer_q[(int'(mru_nm_beat_q) * BUS_ELEMS) + j]
                            <= ext_rd_data[j];
                end

                if (mru_nm_remaining_q <= 32'(BUS_ELEMS)) begin
                    mru_nm_remaining_q <= '0;
                    mru_nm_active_q    <= 1'b0;
                end else begin
                    mru_nm_remaining_q <=
                        mru_nm_remaining_q - 32'(BUS_ELEMS);
                end

                if (mru_nm_flush) begin
                    mru_nm_vector_base_q <=
                        mru_nm_vector_base_q + NMEM_AW'(LANES);
                    mru_nm_beat_q <= '0;
                    for (int lane = 0; lane < LANES; lane++)
                        mru_nm_buffer_q[lane] <= '0;
                end else begin
                    mru_nm_beat_q <= mru_nm_beat_q + 1'b1;
                end
            end
        end
    end

    // ==================================================================
    // NMEM read/write integration and MWU
    // ==================================================================
    logic                     mwu_nmem_req;
    logic [NMEM_AW-1:0]       mwu_nmem_base;
    logic signed [ELEM_W-1:0] nmem_mwu_rdata_int [BUS_ELEMS];
    logic signed [ELEM_W-1:0] mwu_nmem_rdata [BUS_ELEMS];

    logic                     nmem_lsu_req;
    logic                     nmem_lsu_gnt;
    logic                     nmem_mwu_gnt;

    assign nmem_lsu_req = mru_nm_active_q || nvu_valid || !nvu_ready;

    arbiter u_nmem_arbiter (
        .lsu_req  (nmem_lsu_req),
        .mwu_req  (mwu_nmem_req),
        .lsu_gnt  (nmem_lsu_gnt),
        .mwu_gnt  (nmem_mwu_gnt)
    );

    always_comb begin
        for (int j = 0; j < BUS_ELEMS; j++)
            mwu_nmem_rdata[j] = nmem_mwu_gnt ? nmem_mwu_rdata_int[j] : '0;
    end

    logic [NMEM_AW-1:0]       nmem_lsu_rbase_mux;
    logic                     nmem_lsu_we_mux;
    logic [NMEM_AW-1:0]       nmem_lsu_wbase_mux;
    logic signed [ELEM_W-1:0] nmem_lsu_wdata_mux [LANES];
    logic signed [ELEM_W-1:0] nvu_nmem_wdata_perm [LANES];

    data_permute u_nmem_write_permute (
        .mode     (2'd0),
        .in_vec   (nvu_nmem_wdata),
        .out_vec  (nvu_nmem_wdata_perm)
    );

    assign nmem_lsu_rbase_mux = mru_nm_active_q
                               ? mru_nm_vector_base_q
                               : nvu_nmem_rbase;

    always_comb begin
        nmem_lsu_we_mux    = 1'b0;
        nmem_lsu_wbase_mux = '0;
        for (int lane = 0; lane < LANES; lane++)
            nmem_lsu_wdata_mux[lane] = '0;

        if (nvu_nmem_we) begin
            nmem_lsu_we_mux    = 1'b1;
            nmem_lsu_wbase_mux = nvu_nmem_wbase;
            for (int lane = 0; lane < LANES; lane++)
                nmem_lsu_wdata_mux[lane] = nvu_nmem_wdata_perm[lane];
        end else if (mru_nm_flush) begin
            nmem_lsu_we_mux    = 1'b1;
            nmem_lsu_wbase_mux = mru_nm_vector_base_q;
            for (int lane = 0; lane < LANES; lane++)
                nmem_lsu_wdata_mux[lane] = mru_nm_write_data[lane];
        end
    end

    nmem u_nmem (
        .clk        (clk),
        .lsu_we     (nmem_lsu_we_mux),
        .lsu_wbase  (nmem_lsu_wbase_mux),
        .lsu_wdata  (nmem_lsu_wdata_mux),
        .lsu_rbase  (nmem_lsu_rbase_mux),
        .lsu_rdata  (nmem_lsu_rdata_int),
        .mwu_base   (nmem_mwu_gnt ? mwu_nmem_base : '0),
        .mwu_rdata  (nmem_mwu_rdata_int),
        .dbg_addr   (nmem_dbg_addr),
        .dbg_data   (nmem_dbg_data)
    );

    always_comb begin
        for (int lane = 0; lane < LANES; lane++)
            nvu_nmem_rdata[lane] = nmem_lsu_rdata_int[lane];
    end

    mwu u_mwu (
        .clk          (clk),
        .rst_n        (rst_n),
        .cmd_valid    (mwu_valid),
        .cmd_ready    (mwu_ready),
        .src_addr     (mwu_src),
        .dst_addr     (mwu_dst),
        .count        (mwu_count),
        .done         (mwu_done),
        .nmem_req     (mwu_nmem_req),
        .nmem_base    (mwu_nmem_base),
        .nmem_rdata   (mwu_nmem_rdata),
        .ext_we       (ext_we),
        .ext_wr_base  (ext_wr_base),
        .ext_lane_en  (ext_lane_en),
        .ext_wdata    (ext_wdata)
    );

    // The ICU executes one engine at a time. These assertions catch accidental
    // overlap if a future scheduler enables concurrency without adding memory
    // conflict handling.
`ifndef SYNTHESIS
    always_ff @(posedge clk) begin
        if (rst_n) begin
            assert (!(mru_mib_we && nvu_mib_we))
                else $error("npe_top: simultaneous MRU/NVU MIB writes");
            assert (!(mru_nm_flush && nvu_nmem_we))
                else $error("npe_top: simultaneous MRU/NVU NMEM writes");
            assert (!(mmu_valid && (nvu_valid || !nvu_ready)))
                else $error("npe_top: MMU and NVU active simultaneously in v1");
        end
    end
`endif

    // Keep the compatibility parameter and legacy MRU outputs referenced.
    logic _unused;
    assign _unused = ^{mru_nmem_we_legacy,
                       mru_nmem_base_legacy,
                       mru_nmem_wdata_legacy[0],
                       nmem_lsu_gnt};

endmodule
