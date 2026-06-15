// =====================================================================
// File:        rtl/mmu/mmu_pipeline.sv
// Owner:       j782yang
// Purpose:     5 stages: select/innerprod/tree/accum/quantize
// Depends on:  pe.sv, npe_pkg.sv
// Integration: inside mmu_top
// Tested by:   integration L2
// Tools:       verilator, cocotb, gtkwave
// =====================================================================

// TODO(j782yang): implement per docs/interfaces.md and paper section 5.3.
