// =====================================================================
// File:        rtl/mem/ext_mem_model.sv
// Owner:       j782yang
// Purpose:     behavioral external-memory model (course FAQ: model DRAM in
//              the testbench with reasonable latency/bandwidth assumptions)
// Depends on:  npe_pkg.sv
// Integration: read by MRU, written by MWU (BUS_ELEMS elements per cycle);
//              initialized from the compiler's ext_mem.hex image; the debug
//              port lets cocotb inspect results without hierarchy hacks
// Tested by:   exercised by every integration/e2e test
// Tools:       verilator, cocotb
// =====================================================================

module ext_mem_model
  import npe_pkg::*;
#(
    parameter string INIT_FILE = ""
) (
    input  logic                     clk,
    // MRU read port: BUS_ELEMS consecutive elements (combinational)
    input  logic [EXT_AW-1:0]        rd_base,
    output logic signed [ELEM_W-1:0] rd_data [BUS_ELEMS],
    // MWU write port: BUS_ELEMS consecutive elements with per-lane enable
    input  logic                     wr_en,
    input  logic [EXT_AW-1:0]        wr_base,
    input  logic [BUS_ELEMS-1:0]     wr_lane_en,
    input  logic signed [ELEM_W-1:0] wr_data [BUS_ELEMS],
    // debug peek port (testbench only)
    input  logic [EXT_AW-1:0]        dbg_addr,
    output logic signed [ELEM_W-1:0] dbg_data
);

    logic signed [ELEM_W-1:0] mem [2**EXT_AW];

    initial begin
        if (INIT_FILE != "") $readmemh(INIT_FILE, mem);
    end

    always_comb begin
        for (int i = 0; i < BUS_ELEMS; i++)
            rd_data[i] = mem[(rd_base + EXT_AW'(i)) & {EXT_AW{1'b1}}];
        dbg_data = mem[dbg_addr];
    end

    always_ff @(posedge clk) begin
        if (wr_en)
            for (int i = 0; i < BUS_ELEMS; i++)
                if (wr_lane_en[i])
                    mem[(wr_base + EXT_AW'(i)) & {EXT_AW{1'b1}}] <= wr_data[i];
    end

endmodule
