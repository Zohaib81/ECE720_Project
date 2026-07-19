# Progress Report 2 — NPE Overlay Processor

**Course:** ECE 493 / ECE 720 — Machine Learning Hardware Systems
**Project:** Replicating *NPE: An FPGA-based Overlay Processor for Natural Language Processing* (Khan et al., FPGA '21, arXiv:2104.06535)
**Team (GitLab):** akhatgar · guneet.matharu · j782yang · sean.hua · zsaghir
**Reporting period:** Weeks 4–7 (Jun 22 – Jul 19, 2026)
**Repository:** https://git.uwaterloo.ca/ece493-s26/projects/team-15

---

## 1. Project overview and status

**Recap.** NPE evaluates every transformer nonlinearity (softmax, layer normalization, GELU) on one unified piecewise-linear (PWL) approximation datapath instead of per-function hardware, which is what lets a fixed design run different networks by changing only its instruction stream and coefficient tables. Our replication builds (a) a bit-accurate software functional + performance model — the *golden reference* — and (b) a SystemVerilog RTL implementation verified against it in simulation (Verilator + cocotb), driven end-to-end by a BERT-Base encoder, with area/frequency estimates via synthesis to follow.

**Where Report 1 left off (end of Week 3):** the software model core and both compute datapaths existed and were unit-verified; the NVU *control* layer (microprogram controller, NVU top), the memory fabric back half, the compiler back half, and all integration tiers were still ahead.

**Where we are now (end of Week 7).** The software lane is **complete** — model, compiler, and end-to-end build artifacts, at 59 passing tests. The MMU-side hardware is **complete and integration-verified bit-exact** against the golden model across every instruction flag. The NVU control layer is fully implemented and mid-bring-up: the unit tier closed out at **12/12 bit-exact** over the reporting weekend (the last PWL discrepancy was root-caused to the golden model's clamp-segment semantics and fixed), COPY runs bit-exact through the real microprogram path, GELU executes with one remaining datapath defect (shown independent of the PWL block), and VADD/softmax/layernorm are queued behind it. The single planned milestone we did not reach is the full-encoder end-to-end run, which moves to Week 8 with all of its inputs already staged (details and reasons in §2/§3).

| Subsystem | Status (end of Week 7) |
|---|---|
| Software model + compiler (fixed-point, PWL, goldens, BERT reference, ISA, micro-assembler, assembler, encoder program + committed seq-16 artifacts) | **Complete** — 59 unit tests passing; deterministic builds enforced by test |
| Shared contracts (ISA v1.1, microprogram bundle format, `npe_pkg` parameters) | **Frozen** — parameter/naming gaps found in bring-up all resolved on master |
| MMU datapath + control (`mmu_pipeline`, `mmu_top`) | **Complete & integration-verified**: bit-exact vs golden on plain / bias / transpose+scale / accumulate paths |
| Memory fabric (MRU, MIB, MMEM, banked NMEM, permute hook, arbiter, MWU) + ICU | **Complete** — fetch/decode/in-order dispatch, halt + instruction count |
| NVU control (`mpc.sv` 470 lines, `nvu_top.sv` 817 lines) + fixed `pwl_unit`/`vrf`/`vcu` | **Implemented, mid-bring-up**: COPY bit-exact through the real microprogram path; GELU executing (remaining defect confirmed independent of the PWL block — outputs unchanged across three PWL fixes; deferred to Week 8); VADD/SOFTMAX/LAYERNORM next |
| Verification | **Unit tier 12/12, all bit-exact vs the software golden** — PWL verified across all three tables including clamp segments (~1,440 points, sweep ranges derived per-table from each table's knots). Integration: MMU **passing bit-exact** (all four flag paths); NVU partial (COPY bit-exact; GELU under debug). Full three-tier regression runner (`run_all.sh`) in place. Real bugs found and fixed via tests (see §3) |
| Top level (`npe_top`) + end-to-end encoder run | **Not yet run — moved to Week 8.** All inputs pre-staged: top-level testbench, e2e Makefile, encoder test, program + memory image + golden tensors on master |

---

## 2. Progress per team member, per week

Each planned weekly target (per `plan.md`, as re-baselined on Jul 2 — see §3.1) is marked **Met**, **Partially met**, or **Delayed**, with what shipped and why where it shifted. **No target was skipped.**

### akhatgar — Architecture & software model

*Planned:* **W4** FP32 + fixed-point BERT references (re-sequenced from W1 per Report 1) · **W5** micro-assembler + microprograms · **W6** assembler + encoder program + artifacts · **W7** golden support during bring-up; compile this report.

| Wk | Status | Delivered |
|---|---|---|
| 4 | **Met** | FP32 BERT-Base encoder reference (`bert_ref.py`, synthetic weights by default so CI needs no torch; optional HuggingFace path) and the bit-accurate fixed-point encoder (`bert_ref_fixed.py`) — THE end-to-end golden, built on the fixed-point core, PWL, and the per-op engine models. Accuracy gate: fixed-point tracks FP32 at cosine > 0.995 (`test_bert_ref.py`). Suite at 54 tests. |
| 5 | **Met** | Micro-assembler v1.1 (`microasm.py`) + all five microprograms: LSU region tags (`@s0/@s1/@dst/@prm/@prm2`), residual-skip bundles (`?res`), and requantize shifts on VMUL/SMUL (softmax `sh=15`, layernorm `sh=8/23`) so fixed-point stays in Q8.8 instead of saturating. This froze the exact bundle format the microprogram controller decodes. |
| 6 | **Met** | Compiler complete: `assembler.py` (instruction list ↔ `program.hex` + disassembly) and `encoder_program.py` — the full single-encoder program (234 instructions @ seq 16), external-memory image, `golden.npz` (X1/X3/O/Hact), and `manifest.json` (named address maps). Committed the seq-16 build artifacts so RTL tests load them from master. New `test_compiler.py` suite: ISA round-trip on every instruction, encoder op-mix (12 softmax / 2 layernorm / 1 GELU), manifest-vs-golden contract, dispatch layout + HALT guards, deterministic builds. **Suite: 59/59.** `sw/README` rewritten with full layout + reproduce steps. |
| 7 | **Met** | Golden/address-map support during NVU bring-up; fixed the final PWL discrepancy on the golden side — `eval_fixed` now selects the clamp segment at the top knot, matching the verified RTL (the rsqrt table's nearly-flat tail quantizes to a zero slope, which exposed the semantic gap; gelu/exp seams happen to land exactly, hiding it). Verified before merge: zero seam mismatches on all three tables, full 59-test suite green, and `golden.npz` byte-identical — no artifact or table regeneration needed. Compiled this report. |

### j782yang — MMU & memory/control fabric

*Planned:* **W4** MMU memory fabric + MMU control FSM · **W5** NMEM-side memory subsystem · **W6** instruction control unit · **W7** bring-up support + as-built architecture section.

| Wk | Status | Delivered |
|---|---|---|
| 4 | **Met** | MMU memory fabric — `ext_mem_model.sv`, `mib.sv` (three purpose-built MMU read views), `mmem.sv` (16-bit scratchpad), `mru.sv` — plus the five-stage MMU control FSM in `mmu_top.sv`: row / column-block / K-chunk addressing streaming MATMUL through the PE array with bias / transpose / scale / accumulate flags. (Lint was gated on shared `npe_pkg` parameters — flagged precisely, resolved in W5–6; see zsaghir.) |
| 5 | **Met** | NMEM-side subsystem complete: `nmem.sv` (banked, low-order interleaved, full-vector LSU port + MWU bus port), `data_permute.sv` (v1 identity hook for strided/indexed access), `arbiter.sv` (NVU/MWU arbitration), `mwu.sv` (drains NMEM → external at BUS_ELEMS/cycle). |
| 6 | **Met** (ICU one week later than the original pre-baseline plan, on time vs the re-baseline) | `icu.sv`: fetches the compiled program image, decodes the 8-word instruction layout, dispatches in program order (LOAD→MRU, STORE→MWU, MATMUL→MMU, nonlinear→NVU), waits on each engine's done, latches `halted` on HALT and counts retired instructions. Strictly in-order v1 — the paper's cross-engine overlap is a documented performance-model gap with identical functional results. |
| 7 | **Met** | Bring-up support on the MMU/memory side against the generated e2e artifacts; rewrote `architecture_overview.md` §3 from "planned" to "as built" (pipeline, read views, fabric wiring end to end). |

### zsaghir — NVU core, shared contracts, and integration

*Planned:* **W4** VCU integration + microprogram spec · **W5** `npe_pkg` parameter completion + `pwl_unit`/`vrf` fixes + microprogram controller · **W6** `nvu_top` integration · **W7** top-level (`npe_top`) + debug captain.

| Wk | Status | Delivered |
|---|---|---|
| 4 | **Met** | Updated `interfaces.md` with the missing LSU↔NMEM boundaries (correcting the LSU path set to match paper Fig. 4), wrote the `microprog_spec.md` draft (VLIW bundle, slot encodings, per-function listings), and implemented `vcu.sv` — the vector compute unit integrating the ALU/mult/shift/reduce/permute sub-blocks plus the PWL path, dispatched per bundle slot. |
| 5 | **Delayed → landed with W6** (course-load conflict with a graduate-course presentation, communicated in advance) | Delivered in the W5/W6 combined push: `npe_pkg.sv` completion (FRAC, sat16(), EXT/MIB/MMEM/NMEM address widths, BUS_ELEMS, lane calculations, and a **NUM_PE simulation/paper split**), `vrf.sv` corrected (true 32-entry full-width register file) then **upgraded to 8R/4W multi-port** for 3 VCU slots + LSU, `pwl_unit.sv` parameter and table-decode fixes, and `vcu.sv` shift-then-saturate VMUL (required by softmax/layernorm requantization). Designed `mpc.sv`: ICU-commanded, decodes microprogram bundles, drives LSU/VCU/SCU. |
| 6 | **Met (late)** | `nvu_top.sv` (817 lines) integrating MPC + LSU + VRF + VCU + SRF + SCU + PWL units — address generation, micro-op sequencing, memory transfers, instruction completion. `mpc.sv` extended for tensor iteration, row/chunk tracking, multi-pass softmax/layernorm execution, partial-vector handling, and bundle-completion synchronization. Fixed the FLG_*/FLAG_* naming mismatch blocking the MMU. |
| 7 | **Partially met** | Debug-captain role active: fixed the GELU PWL-retire deadlock (registered PWL response + segment-index fix), aligned `PWL_MAX_SEGMENTS` to the frozen 32-segment tables, then fixed the shared clamp-segment selection fault the widened PWL sweep exposed (unit caps selection at nseg-1 and extrapolated past the top knot) and completed the table header to include all segments — **gelu and exp bit-exact across every segment including the clamp**. GELU executes; the remaining datapath defect (4/128 elements correct, independent of the PWL block) carries to Week 8. *Carried:* `npe_top.sv` wiring moves to Week 8 (see §3.8); its consumers (top testbench, e2e Makefile, encoder test, artifacts) are already staged. |

### sean.hua — NVU sub-blocks, workload bring-up & coordination

*Planned:* **W4** load/store unit · **W5** e2e scaffolding + coordination · **W6** top-level testbench + e2e Makefile · **W7** drive the encoder end-to-end.

| Wk | Status | Delivered |
|---|---|---|
| 4 | **Met** | `lsu.sv` implemented and merged: routes full-vector transfers MMEM→LSU, NMEM→LSU, LSU→MIB, LSU→NMEM behind a request/ready interface — after first auditing the LSU boundary set against paper Fig. 4 and driving the `interfaces.md` correction. |
| 5 | **Met** | End-to-end scaffolding and rails (`testing/e2e/` layout + README flow); weekly progress-log collection and coordination through the crunch weeks. |
| 6 | **Met** | Top-level testbench `tb_npe.sv` + `testing/e2e/Makefile` merged; proposed the `npe_top` port contract (start/halted/instr_count + EXT/MMEM/NMEM debug-read ports) ahead of the module so the harness and module converge. Fixed a real signedness bug in `scu.sv` SMUL rounding (negative products mis-shifted) within a day of the verification report, confirmed by re-running the exact failing case. |
| 7 | **Partially met** | Encoder-run rails are fully staged (`test_encoder.py` present; program + memory image + goldens on master). *Carried:* the actual end-to-end drive moves with `npe_top` to Week 8 — this was the plan's L10 step and is blocked solely on the top-level wiring. |

### guneet.matharu — Verification

*Planned:* **W4** integration harness (build-ahead) · **W5** unit-test backfill for every implemented block · **W6** integration tier live (MMU + NVU) · **W7** regression + fix-verification.

| Wk | Status | Delivered |
|---|---|---|
| 4 | **Met** | Built the integration harness ahead of its DUTs: `testing/integration/` Makefile, flat wrapper for interface-port DUTs, reusable valid/ready driver (`handshake.py`), GELU-path and MMU-matmul tests. Unblocked tree-wide Verilator parsing by fixing committed merge-conflict markers in `npe_pkg.sv` and parse errors in three more files; reported every remaining semantic lint error to owners with exact file:line. |
| 5 | **Met** | Unit-test backfill complete — every implemented block tested (12 unit tests): PWL unit (bit-exact vs `pwl_fixed` across all three tables), VRF (incl. the read-before-write property the MPC depends on), SRF, SCU (SADD/SMUL at shamt 0/8/23, multi-cycle SDIV), permute (exhaustive). **Caught a real silicon-style bug**: SCU SMUL signedness fault (lints clean, only surfaces in simulation — negative products saturated to 2⁶³−1). Also flagged, with owners: the PWL table-decode declaration bug, VRF depth bug, `PWL_MAX_SEGMENTS` truncation, and the missing `npe_pkg` symbols. |
| 6 | **Met** | Integration tier live. **MMU matmul integration PASSING — bit-exact vs `mmu_model.py` across all four flag paths** (plain, bias, transpose+scale i.e. the QKᵀ/√dₖ shape, ACC_EN K-tiling), driving the real MIB/MMEM fabric. NVU harness + `test_nvu_funcs.py` delivered (drives `nvu_top` through the real microprograms): **COPY bit-exact**; localized the GELU deadlock to a single micro-instruction (MPC stuck at uPC=1, PWL never retiring) — the diagnosis behind the W7 fix. Hardened the flow: relative paths, SIM_BUILD relocation, reduced-size elaboration define, tracing off by default after diagnosing a waveform-dump hang. |
| 7 | **Met** | Closed the unit tier at **12/12 bit-exact**. Built the full regression rail (`run_all.sh`: unit → integration → e2e with per-tier PASS/FAIL, non-fail-fast, CI-gating exit code). **Found and fixed two false-pass defects in the reporting scripts themselves** (cocotb failures invisible to make's exit code; a stub e2e runner returning success) — both failed toward reporting success and would have produced a false accuracy sign-off; treated as the process lesson of the period. Rewrote `test_vrf.py` for the new 8R/4W multi-port VRF (widths derived from the DUT; write-port priority verified) — PASSING. Rewrote the PWL sweep to derive ranges per table from each table's own knots (hitting every knot, its ±1 neighbours, and the clamp), which exposed the shared clamp-segment fault as affecting all three tables and cornered the final rsqrt discrepancy to the coefficient/golden side — verified the fixes to 12/12 same day. |

---

## 3. Refinements to the plan

1. **Plan re-baselined (Jul 2).** At the halfway mark we re-planned Weeks 5–10 against the as-built repository — same scope and roles, resequenced dependencies (e.g. ICU to Week 6, integration tier to Week 6). §2 statuses are reported against this re-baseline, with pre-baseline deltas noted inline.
2. **Simulation sizing split.** `npe_pkg` now separates paper-scale from simulation-scale parameters (NUM_PE 128 vs simulation value; LANES/VEC_W lane calculations). Functional verification runs at reduced size for tractable Verilator turnarounds; Week-8/9 synthesis targets the paper-scale parameters for the area/frequency numbers.
3. **Microprogram format v1.1.** The bundle format gained LSU region tags, conditional (residual-skip) bundles, and explicit requantize shifts on VMUL/SMUL — fixed-point scaling requirements that surfaced when the softmax/layernorm listings were made executable. The micro-assembler, the golden NVU model, and the MPC all implement the same frozen format.
4. **PWL table capacity corrected.** `PWL_MAX_SEGMENTS` raised 16 → 32 with the memory depth matched to the frozen 97-word tables (the 30-segment rsqrt table was being truncated).
5. **VRF upgraded to multi-port.** Bring-up showed the 1R/1W file serialized the MPC's slot traffic; it is now 8R/4W (three VCU slots + LSU), beyond the original plan's design.
6. **In-order execution as the documented performance gap.** The ICU dispatches strictly in order and the MPC serializes bundle slots (correctness-first); the paper's cross-engine overlap (softmax hidden under independent matmuls) is deliberately deferred and booked as a performance-model term — functional results are identical.
7. **Verification-driven bug ledger.** The tiered methodology is demonstrably working; representative catches this period: committed merge-conflict markers blocking tree-wide parsing; the SCU SMUL signedness fault (lints clean, simulation-only); the PWL table-decode declaration bug; the VRF depth bug; the GELU PWL-retire deadlock localized to one micro-instruction; the shared PWL clamp-segment selection fault (exposed only when the sweep was widened to each table's full domain); a golden-side clamp-semantics mismatch where the RTL was right and the reference was wrong (rsqrt's zero-quantized tail slope); and two false-pass defects in the verification reporting scripts themselves — a reminder that test infrastructure is also code under test. Each was reported with a minimal repro and fixed by its owner, most within a day — this ledger feeds the final report's testing-methodology section.
8. **Full-encoder milestone moved Week 7 → Week 8.** The NVU control layer (the project's critical path) landed roughly a week late after a graduate-course conflict, absorbing the top-level (`npe_top`) wiring week. Mitigations already in place: every e2e input is staged on master (top testbench, e2e Makefile, encoder test, compiled program, memory image, golden tensors), the MMU half is integration-verified bit-exact, and NVU functions are passing one by one. Week 8 = remaining NVU functions bit-exact → `npe_top` wiring → the seq-16 encoder run; Week 9 absorbs synthesis + results with the poster/report weeks unchanged.

---

## 4. Outlook — Weeks 8–10

**Week 8:** finish NVU function bring-up (GELU → VADD → softmax → layernorm, each bit-exact vs the golden in `test_nvu_funcs`); wire `npe_top` (ICU + memory fabric + MMU + NVU); first chained `LOAD → MATMUL → SOFTMAX` at top level; then the full seq-16 encoder end-to-end with X1/X3 compared bit-exact against `golden.npz` and the cycle count recorded against the performance model. **Week 9:** scaling sweep (cycles vs sequence length vs prediction), synthesis for area/frequency (MMU at paper-scale 128 PEs for the DSP-count comparison; NVU), verification/coverage report, reproducibility script. **Week 10 → submission:** poster (with a live seq-16 demo), final report assembly (IEEE 2-column; RTL, testing, software/results sections mapped to owners), final regression on the submission commit.
