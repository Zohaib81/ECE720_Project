// =====================================================================
// File:        rtl/mem/nmem.sv
// Owner:       j782yang
// Purpose:     NVU scratchpad (paper 6.3) — banked single-port memories with
//              full-vector load/store per cycle
// Depends on:  npe_pkg.sv, data_permute.sv
// Integration: LSU vector read/write (through data_permute); MWU bus read
//              (through arbiter.sv); debug peek for tests
// Tested by:   testing/unit/test_nmem.py, integration tests
// Tools:       verilator, cocotb
// =====================================================================
//
// The paper builds NMEM from LANES single-port banks, low-order interleaved,
// so one full vector loads/stores per cycle (section 6.3). Behaviorally a flat
// array with vector views is equivalent for contiguous access — the bank
// structure matters for strided access timing, which v1 does not use (the
// encoder layout keeps every vector contiguous; see rtl/docs/interfaces.md).

module nmem
  import npe_pkg::*;
(
    input  logic                      clk,
    // LSU vector port (read + write), already permuted by data_permute
    input  logic                      lsu_we,
    input  logic [NMEM_AW-1:0]        lsu_wbase,
    input  logic signed [ELEM_W-1:0]  lsu_wdata [LANES],
    input  logic [NMEM_AW-1:0]        lsu_rbase,
    output logic signed [ELEM_W-1:0]  lsu_rdata [LANES],
    // MWU bus read port (BUS_ELEMS consecutive)
    input  logic [NMEM_AW-1:0]        mwu_base,
    output logic signed [ELEM_W-1:0]  mwu_rdata [BUS_ELEMS],
    // debug peek
    input  logic [NMEM_AW-1:0]        dbg_addr,
    output logic signed [ELEM_W-1:0]  dbg_data
);

    logic signed [ELEM_W-1:0] mem [2**NMEM_AW];

    always_comb begin
        for (int i = 0; i < LANES; i++)
            lsu_rdata[i] = mem[(lsu_rbase + NMEM_AW'(i)) & {NMEM_AW{1'b1}}];
        for (int i = 0; i < BUS_ELEMS; i++)
            mwu_rdata[i] = mem[(mwu_base + NMEM_AW'(i)) & {NMEM_AW{1'b1}}];
        dbg_data = mem[dbg_addr];
    end

    always_ff @(posedge clk) begin
        if (lsu_we)
            for (int i = 0; i < LANES; i++)
                mem[(lsu_wbase + NMEM_AW'(i)) & {NMEM_AW{1'b1}}] <= lsu_wdata[i];
    end

endmodule
