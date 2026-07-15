// =====================================================================
// File:        testing/integration/tb_nvu.sv
// Owner:       guneet.matharu
// Purpose:     integration harness — NVU + MMEM + NMEM + MIB, with testbench
//              load/peek ports for cocotb
// Depends on:  rtl/common/npe_pkg.sv, rtl/nvu/* (incl. mpc, nvu_top),
//              rtl/mem/{mib,mmem,nmem,data_permute}.sv
// Tested by:   testing/integration/test_nvu_funcs.py
// Tools:       verilator, cocotb
// =====================================================================
//
// The testbench plays the MMU's role (preloads MMEM via a poke port) and the
// MRU's role (preloads NMEM params via a poke port), then issues NVU commands
// exactly as the ICU would, and peeks results from NMEM / MIB.

module tb_nvu
  import npe_pkg::*;
#(
    parameter string MPROG_FILE = "",
    parameter string GELU_FILE  = "",
    parameter string EXP_FILE   = "",
    parameter string RSQRT_FILE = ""
) (
    input  logic                      clk,
    input  logic                      rst_n,
    // command
    input  logic                      cmd_valid,
    output logic                      cmd_ready,
    input  logic [5:0]                op,
    input  logic [7:0]                flags,
    input  logic [1:0]                dst_mem,
    input  logic [29:0]               dst_addr,
    input  logic [1:0]                s0_mem,
    input  logic [29:0]               s0_addr,
    input  logic [1:0]                s1_mem,
    input  logic [29:0]               s1_addr,
    input  logic [31:0]               dim_m,
    input  logic [31:0]               dim_n,
    input  logic [31:0]               imm,
    output logic                      done,
    // MMEM poke (tb plays the MMU)
    input  logic                      mmem_poke_we,
    input  logic [MMEM_AW-1:0]        mmem_poke_base,
    input  logic signed [ELEM_W-1:0]  mmem_poke_data [NUM_PE],
    // NMEM poke (tb plays the MRU: params, residual inputs)
    input  logic                      nmem_poke_we,
    input  logic [NMEM_AW-1:0]        nmem_poke_base,
    input  logic signed [ELEM_W-1:0]  nmem_poke_data [LANES],
    // peeks
    input  logic [NMEM_AW-1:0]        nmem_dbg_addr,
    output logic signed [ELEM_W-1:0]  nmem_dbg_data,
    input  logic [MIB_AW-1:0]         mib_dbg_addr,
    output logic signed [ELEM_W-1:0]  mib_dbg_data
);

    // ---- NVU <-> memory nets ----
    logic [MMEM_AW-1:0]        mmem_base;
    logic signed [ELEM_W-1:0]  mmem_rdata [LANES];
    logic [NMEM_AW-1:0]        nmem_rbase;
    logic signed [ELEM_W-1:0]  nmem_rdata [LANES];
    logic                      nvu_nmem_we;
    logic [NMEM_AW-1:0]        nvu_nmem_wbase;
    logic signed [ELEM_W-1:0]  nvu_nmem_wdata [LANES];
    logic                      mib_we;
    logic [MIB_AW-1:0]         mib_base;
    logic signed [ELEM_W-1:0]  mib_wdata [LANES];

    // nvu_top also has a MIB read path; these ops never read MIB, so tie the
    // read data to 0 and leave the read address dangling.
    logic [MIB_AW-1:0]         mib_rbase_unused;
    logic signed [ELEM_W-1:0]  mib_rd_tie [LANES];
    initial for (int i = 0; i < LANES; i++) mib_rd_tie[i] = '0;

    nvu_top #(.MPROG_FILE(MPROG_FILE), .GELU_FILE(GELU_FILE),
              .EXP_FILE(EXP_FILE), .RSQRT_FILE(RSQRT_FILE)) u_nvu (
        .clk(clk), .rst_n(rst_n),
        .cmd_valid(cmd_valid), .cmd_ready(cmd_ready),
        .op(op), .flags(flags),
        .dst_mem(dst_mem), .dst_addr(dst_addr),
        .s0_mem(s0_mem), .s0_addr(s0_addr),
        .s1_mem(s1_mem), .s1_addr(s1_addr),
        .dim_m(dim_m), .dim_n(dim_n), .imm(imm), .done(done),
        .mmem_base(mmem_base), .mmem_rdata(mmem_rdata),
        .nmem_rbase(nmem_rbase), .nmem_rdata(nmem_rdata),
        .nmem_we(nvu_nmem_we), .nmem_wbase(nvu_nmem_wbase), .nmem_wdata(nvu_nmem_wdata),
        .mib_rbase(mib_rbase_unused), .mib_rdata(mib_rd_tie),
        .mib_we(mib_we), .mib_base(mib_base), .mib_wdata(mib_wdata)
    );

    // ---- MMEM (NVU reads; tb pokes through the MMU write port) ----
    logic signed [ELEM_W-1:0]  acc_unused [NUM_PE];
    mmem u_mmem (
        .clk(clk),
        .mmu_we(mmem_poke_we), .mmu_base(mmem_poke_base), .mmu_wdata(mmem_poke_data),
        .acc_base(MMEM_AW'(0)), .acc_data(acc_unused),
        .lsu_base(mmem_base), .lsu_rdata(mmem_rdata),
        .dbg_addr(MMEM_AW'(0)), .dbg_data()
    );

    // ---- NMEM behind data_permute (identity) + tb poke mux ----
    logic signed [ELEM_W-1:0] perm_wdata [LANES];
    data_permute u_perm (.mode(2'd0), .in_vec(nvu_nmem_wdata), .out_vec(perm_wdata));

    logic                     nmem_we_mux;
    logic [NMEM_AW-1:0]       nmem_wbase_mux;
    logic signed [ELEM_W-1:0] nmem_wdata_mux [LANES];
    always_comb begin
        if (nvu_nmem_we) begin
            nmem_we_mux    = 1'b1;
            nmem_wbase_mux = nvu_nmem_wbase;
            nmem_wdata_mux = perm_wdata;
        end else begin
            nmem_we_mux    = nmem_poke_we;
            nmem_wbase_mux = nmem_poke_base;
            nmem_wdata_mux = nmem_poke_data;
        end
    end

    logic signed [ELEM_W-1:0] mwu_unused [BUS_ELEMS];
    nmem u_nmem (
        .clk(clk),
        .lsu_we(nmem_we_mux), .lsu_wbase(nmem_wbase_mux), .lsu_wdata(nmem_wdata_mux),
        .lsu_rbase(nmem_rbase), .lsu_rdata(nmem_rdata),
        .mwu_base(NMEM_AW'(0)), .mwu_rdata(mwu_unused),
        .dbg_addr(nmem_dbg_addr), .dbg_data(nmem_dbg_data)
    );

    // ---- MIB (NVU writes through the LSU port; tb peeks) ----
    logic                     bus_we_n;
    logic [MIB_AW-1:0]        bus_base_n;
    logic [BUS_ELEMS-1:0]     bus_lane_n;
    logic signed [ELEM_W-1:0] bus_wdata_n [BUS_ELEMS];
    logic signed [ELEM_W-1:0] a_unused [MACS_PER_PE];
    logic signed [ELEM_W-1:0] g_unused [MACS_PER_PE][NUM_PE];
    logic signed [ELEM_W-1:0] bias_unused [NUM_PE];
    initial begin
        bus_we_n = 1'b0; bus_base_n = '0; bus_lane_n = '0;
        for (int i = 0; i < BUS_ELEMS; i++) bus_wdata_n[i] = '0;
    end

    mib u_mib (
        .clk(clk),
        .bus_we(bus_we_n), .bus_base(bus_base_n),
        .bus_lane_en(bus_lane_n), .bus_wdata(bus_wdata_n),
        .lsu_we(mib_we), .lsu_base(mib_base), .lsu_wdata(mib_wdata),
        .a_base(MIB_AW'(0)), .a_data(a_unused),
        .g_base(MIB_AW'(0)), .g_stride_i(MIB_AW'(0)), .g_stride_p(MIB_AW'(0)),
        .g_data(g_unused),
        .bias_base(MIB_AW'(0)), .bias_data(bias_unused),
        .dbg_addr(mib_dbg_addr), .dbg_data(mib_dbg_data)
    );

endmodule
