// =====================================================================
// File:        rtl/mem/mib.sv
// Owner:       j782yang
// Purpose:     MMU input buffer (paper 5.1/5.2): staged operands for matmul
// Depends on:  npe_pkg.sv
// Integration: written by MRU (bus port) and NVU LSU (vector port); read by
//              the MMU through three purpose-built read views:
//                a-port    : 16 consecutive elements (one A-row chunk)
//                grid-port : [16][NUM_PE] gather  addr = base + i*si + p*sp
//                            (si=N,sp=1 normal; si=1,sp=K for transpose-B)
//                bias-port : NUM_PE consecutive elements
// Tested by:   testing/integration/test_mmu_matmul.py
// Tools:       verilator, cocotb
// =====================================================================
//
// Behavioral memory: combinational reads, synchronous writes. On silicon this
// becomes banked BRAM with the data-selection network of the paper's stage 1;
// the read-view abstraction keeps that detail out of the MMU's FSM.

module mib
  import npe_pkg::*;
(
    input  logic                     clk,
    // MRU bus write port
    input  logic                     bus_we,
    input  logic [MIB_AW-1:0]        bus_base,
    input  logic [BUS_ELEMS-1:0]     bus_lane_en,
    input  logic signed [ELEM_W-1:0] bus_wdata [BUS_ELEMS],
    // NVU LSU vector port (write-back of nonlinear results, LANES wide)
    input  logic                     lsu_we,
    input  logic [MIB_AW-1:0]        lsu_base,
    input  logic signed [ELEM_W-1:0] lsu_wdata [LANES],
    // MMU a-port: one 16-element A-row chunk
    input  logic [MIB_AW-1:0]        a_base,
    output logic signed [ELEM_W-1:0] a_data [MACS_PER_PE],
    // MMU grid-port: B operands for every PE
    input  logic [MIB_AW-1:0]        g_base,
    input  logic [MIB_AW-1:0]        g_stride_i,
    input  logic [MIB_AW-1:0]        g_stride_p,
    output logic signed [ELEM_W-1:0] g_data [MACS_PER_PE][NUM_PE],
    // MMU bias-port: NUM_PE consecutive elements
    input  logic [MIB_AW-1:0]        bias_base,
    output logic signed [ELEM_W-1:0] bias_data [NUM_PE],
    // debug peek (testbench only)
    input  logic [MIB_AW-1:0]        dbg_addr,
    output logic signed [ELEM_W-1:0] dbg_data
);

    logic signed [ELEM_W-1:0] mem [2**MIB_AW];

    always_comb begin
        for (int i = 0; i < MACS_PER_PE; i++)
            a_data[i] = mem[(a_base + MIB_AW'(i)) & {MIB_AW{1'b1}}];
        for (int i = 0; i < MACS_PER_PE; i++)
            for (int p = 0; p < NUM_PE; p++)
                g_data[i][p] = mem[(g_base + MIB_AW'(i) * g_stride_i
                                          + MIB_AW'(p) * g_stride_p) & {MIB_AW{1'b1}}];
        for (int p = 0; p < NUM_PE; p++)
            bias_data[p] = mem[(bias_base + MIB_AW'(p)) & {MIB_AW{1'b1}}];
        dbg_data = mem[dbg_addr];
    end

    always_ff @(posedge clk) begin
        if (bus_we)
            for (int i = 0; i < BUS_ELEMS; i++)
                if (bus_lane_en[i])
                    mem[(bus_base + MIB_AW'(i)) & {MIB_AW{1'b1}}] <= bus_wdata[i];
        if (lsu_we)
            for (int i = 0; i < LANES; i++)
                mem[(lsu_base + MIB_AW'(i)) & {MIB_AW{1'b1}}] <= lsu_wdata[i];
    end

endmodule
