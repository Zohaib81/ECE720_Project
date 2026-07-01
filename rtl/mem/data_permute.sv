// =====================================================================
// File:        rtl/mem/data_permute.sv
// Owner:       j782yang
// Purpose:     NMEM data-permutation stage (paper 6.3: "logic for data
//              permutation ... required for strided and indexed accesses")
// Depends on:  npe_pkg.sv
// Integration: sits between the LSU and nmem.sv vector ports
// Tested by:   covered by integration tests (identity mode)
// Tools:       verilator
// =====================================================================
//
// v1 mode: identity (contiguous vectors). The BERT encoder memory layout is
// arranged by the compiler so every NVU vector access is contiguous, which is
// why identity suffices end to end. The module exists so the strided/indexed
// modes (mode=1: stride gather; mode=2: index gather) can be added here later
// WITHOUT touching the LSU or NMEM — that is the week-8+ stretch, and the
// hook-point is what this file documents.

module data_permute
  import npe_pkg::*;
(
    input  logic [1:0]                mode,        // 0=identity (v1)
    input  logic signed [ELEM_W-1:0]  in_vec  [LANES],
    output logic signed [ELEM_W-1:0]  out_vec [LANES]
);

    always_comb begin
        for (int i = 0; i < LANES; i++)
            out_vec[i] = in_vec[i];     // identity; strided/indexed land here
    end

    // mode is unused in v1 — referenced to keep lint quiet and the port stable
    logic [1:0] mode_unused;
    assign mode_unused = mode;

endmodule
