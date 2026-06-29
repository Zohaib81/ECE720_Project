// =====================================================================
// File:        rtl/mem/mmem.sv
// Owner:       j782yang
// Purpose:     MMU scratchpad (paper 5.2/5.4): always 16-bit contents
// Depends on:  npe_pkg.sv
// Integration: written by the MMU quantize stage (NUM_PE elements/cycle);
//              read by the NVU LSU (LANES vector port) and by the MMU for
//              the ACC_EN preload; debug peek for tests
// Tested by:   testing/integration/test_mmu_matmul.py
// Tools:       verilator, cocotb
// =====================================================================

module mmem
  import npe_pkg::*;
(
    input  logic                      clk,
    // MMU result write port (one column-block: NUM_PE consecutive elements)
    input  logic                      mmu_we,
    input  logic [MMEM_AW-1:0]        mmu_base,
    input  logic signed [ELEM_W-1:0]  mmu_wdata [NUM_PE],
    // MMU ACC_EN preload read (NUM_PE consecutive, combinational)
    input  logic [MMEM_AW-1:0]        acc_base,
    output logic signed [ELEM_W-1:0]  acc_data [NUM_PE],
    // NVU LSU vector read port (LANES consecutive)
    input  logic [MMEM_AW-1:0]        lsu_base,
    output logic signed [ELEM_W-1:0]  lsu_rdata [LANES],
    // debug peek
    input  logic [MMEM_AW-1:0]        dbg_addr,
    output logic signed [ELEM_W-1:0]  dbg_data
);

    logic signed [ELEM_W-1:0] mem [2**MMEM_AW];

    always_comb begin
        for (int p = 0; p < NUM_PE; p++)
            acc_data[p] = mem[(acc_base + MMEM_AW'(p)) & {MMEM_AW{1'b1}}];
        for (int i = 0; i < LANES; i++)
            lsu_rdata[i] = mem[(lsu_base + MMEM_AW'(i)) & {MMEM_AW{1'b1}}];
        dbg_data = mem[dbg_addr];
    end

    always_ff @(posedge clk) begin
        if (mmu_we)
            for (int p = 0; p < NUM_PE; p++)
                mem[(mmu_base + MMEM_AW'(p)) & {MMEM_AW{1'b1}}] <= mmu_wdata[p];
    end

endmodule
