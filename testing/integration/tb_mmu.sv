// =====================================================================
// File:        testing/integration/tb_mmu.sv
// Owner:       guneet.matharu
// Purpose:     integration harness — MIB + MMU + MMEM wired exactly as in
//              npe_top, with testbench load/peek ports for cocotb
// Depends on:  rtl/common/npe_pkg.sv, rtl/mem/mib.sv, rtl/mem/mmem.sv,
//              rtl/mmu/mmu_top.sv (+ mmu_pipeline/pe/mac/adder_tree)
// Tested by:   testing/integration/test_mmu_matmul.py
// Tools:       verilator, cocotb
// =====================================================================
//
// The real MIB and MMEM are instantiated around mmu_top so the test drives the
// actual memory fabric, not a Python model. The test loads matrices into MIB
// through its bus write port (tb_we/tb_base/tb_wdata) and reads results back out
// of MMEM through its debug port (dbg_addr/dbg_data). The NVU-side LSU ports of
// MIB/MMEM are unused here and tied off.

module tb_mmu
  import npe_pkg::*;
(
    input  logic                      clk,
    input  logic                      rst_n,
    // testbench preload into MIB (bus port)
    input  logic                      tb_we,
    input  logic [MIB_AW-1:0]         tb_base,
    input  logic signed [ELEM_W-1:0]  tb_wdata [BUS_ELEMS],
    // MATMUL command
    input  logic                      cmd_valid,
    output logic                      cmd_ready,
    input  logic [29:0]               s0_addr,
    input  logic [29:0]               s1_addr,
    input  logic [29:0]               dst_addr,
    input  logic [31:0]               dim_m,
    input  logic [31:0]               dim_n,
    input  logic [31:0]               dim_k,
    input  logic [7:0]                flags,
    input  logic [31:0]               imm,
    output logic                      done,
    // result peek
    input  logic [MMEM_AW-1:0]        dbg_addr,
    output logic signed [ELEM_W-1:0]  dbg_data
);

    // MIB <-> MMU wiring
    logic [MIB_AW-1:0]        a_base, g_base, g_si, g_sp, bias_base;
    logic signed [ELEM_W-1:0] a_data [MACS_PER_PE];
    logic signed [ELEM_W-1:0] g_data [MACS_PER_PE][NUM_PE];
    logic signed [ELEM_W-1:0] bias_data [NUM_PE];

    // unused MIB LSU port tie-off
    logic                     lsu_we_n;
    logic [MIB_AW-1:0]        lsu_base_n;
    logic signed [ELEM_W-1:0] lsu_wdata_n [LANES];
    initial begin
        lsu_we_n = 1'b0; lsu_base_n = '0;
        for (int i = 0; i < LANES; i++) lsu_wdata_n[i] = '0;
    end

    mib u_mib (
        .clk(clk),
        .bus_we(tb_we), .bus_base(tb_base),
        .bus_lane_en({BUS_ELEMS{1'b1}}), .bus_wdata(tb_wdata),
        .lsu_we(lsu_we_n), .lsu_base(lsu_base_n), .lsu_wdata(lsu_wdata_n),
        .a_base(a_base), .a_data(a_data),
        .g_base(g_base), .g_stride_i(g_si), .g_stride_p(g_sp), .g_data(g_data),
        .bias_base(bias_base), .bias_data(bias_data),
        .dbg_addr(MIB_AW'(0)), .dbg_data()
    );

    // MMEM <-> MMU wiring
    logic [MMEM_AW-1:0]       acc_base, wbase;
    logic signed [ELEM_W-1:0] acc_data [NUM_PE];
    logic                     mmem_we;
    logic signed [ELEM_W-1:0] wdata [NUM_PE];
    logic [MMEM_AW-1:0]       lsu_rbase_n;
    logic signed [ELEM_W-1:0] lsu_rdata_n [LANES];
    initial lsu_rbase_n = '0;

    mmem u_mmem (
        .clk(clk),
        .mmu_we(mmem_we), .mmu_base(wbase), .mmu_wdata(wdata),
        .acc_base(acc_base), .acc_data(acc_data),
        .lsu_base(lsu_rbase_n), .lsu_rdata(lsu_rdata_n),
        .dbg_addr(dbg_addr), .dbg_data(dbg_data)
    );

    mmu_top u_mmu (
        .clk(clk), .rst_n(rst_n),
        .cmd_valid(cmd_valid), .cmd_ready(cmd_ready),
        .s0_addr(s0_addr), .s1_addr(s1_addr), .dst_addr(dst_addr),
        .dim_m(dim_m), .dim_n(dim_n), .dim_k(dim_k),
        .flags(flags), .imm(imm), .done(done),
        .mib_a_base(a_base), .mib_a_data(a_data),
        .mib_g_base(g_base), .mib_g_stride_i(g_si), .mib_g_stride_p(g_sp),
        .mib_g_data(g_data),
        .mib_bias_base(bias_base), .mib_bias_data(bias_data),
        .mmem_acc_base(acc_base), .mmem_acc_data(acc_data),
        .mmem_we(mmem_we), .mmem_wbase(wbase), .mmem_wdata(wdata)
    );

endmodule
