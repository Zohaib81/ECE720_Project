// =====================================================================
// File:        rtl/mem/arbiter.sv
// Owner:       j782yang
// Purpose:     NMEM access arbiter between the NVU (LSU) and the MWU
//              (paper 6.3: "arbitration logic to allow access from both")
// Depends on:  npe_pkg.sv
// Integration: inside npe_top, in front of nmem.sv
// Tested by:   integration tests (e2e STORE after NVU ops)
// Tools:       verilator
// =====================================================================
//
// v1 executes instructions in order, so the LSU and MWU are never active in
// the same cycle by construction — the arbiter is a fixed-priority grant
// (LSU wins) that exists so the overlap-capable schedule (paper 7.2.1) can
// be brought up later without re-wiring.

module arbiter
  import npe_pkg::*;
(
    input  logic lsu_req,
    input  logic mwu_req,
    output logic lsu_gnt,
    output logic mwu_gnt
);

    assign lsu_gnt = lsu_req;
    assign mwu_gnt = mwu_req && !lsu_req;

endmodule
