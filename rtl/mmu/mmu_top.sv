// =====================================================================
// File:        rtl/mmu/mmu_top.sv
// Owner:       j782yang
// Purpose:     MMU wrapper; valid/ready; NUM_PE param
// Depends on:  mmu_pipeline.sv, handshake_if.sv
// Integration: into npe_top; reads MIB, writes MMEM
// Tested by:   integration L2/L3
// Tools:       verilator, cocotb, gtkwave
// =====================================================================

// TODO(j782yang): implement per docs/interfaces.md and paper section 5.3.
