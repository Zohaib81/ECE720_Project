# Progress Report 1 — NPE Overlay Processor

**Course:** ECE 493 / ECE 720 — Machine Learning Hardware Systems
**Project:** Replicating *NPE: An FPGA-based Overlay Processor for Natural Language Processing* (Khan et al., FPGA '21, arXiv:2104.06535)
**Team (GitLab):** akhatgar · guneet.matharu · j782yang · sean.hua · zsaghir
**Reporting period:** Weeks 1–3 (Jun 7 – Jun 21, 2026)
**Repository:** https://git.uwaterloo.ca/ece493-s26/projects/team-15

---

## 1. Project overview

**What NPE is.** NPE is a software-programmable *overlay* processor for transformer (BERT) inference on FPGA. Its distinguishing idea is that every nonlinear function in the network — softmax, layer normalization, and GELU — is evaluated on a single **unified piecewise-linear (PWL) approximation** datapath, instead of the dedicated per-function hardware blocks used by prior accelerators. Because the nonlinearities are just coefficient tables fed to one shared datapath, a single fixed hardware design can run different (and future) networks by swapping only the instruction stream and the tables — this is the "overlay" property. The architecture has two compute engines that exchange data through on-chip buffers: a **Matrix Multiply Unit (MMU)**, a parameterized array of multiply-accumulate processing elements, and the **Nonlinear Vector Unit (NVU)** — the paper's key contribution — which hosts the PWL unit alongside generic vector and scalar operations under a microprogram controller.

**Our objective.** Reproduce the paper's results through (a) a bit-accurate functional **and** performance software model of NPE, and (b) a SystemVerilog RTL implementation validated against that model in simulation (Verilator + cocotb), driven end-to-end by a BERT-Base encoder workload. The software model is the *golden reference*: the RTL is correct when its output matches the model bit-for-bit within the fixed-point and approximation error bounds. We additionally target FPGA/ASIC area and operating-frequency estimates via synthesis (no physical-board deployment).

**How the work is split.** Five workstreams, each owned end-to-end: architecture and software model (**akhatgar**); MMU and the memory/control fabric (**j782yang**); NVU core, the shared RTL contracts, and integration (**zsaghir**); NVU compute sub-blocks, workload bring-up, and coordination (**sean.hua**); and verification (**guneet.matharu**). The golden-model methodology lets each RTL module be developed and unit-tested independently against the software reference before any integration.

**Where we stand at the end of Week 3.** The software model is complete and unit-tested (50 tests). The shared contracts that let the five workstreams proceed in parallel — the instruction set, the parameter/interface packages, and the handshake — are frozen. The MMU datapath is implemented end-to-end and its processing element is bit-exact against the golden model; the NVU vector compute blocks are implemented and unit-verified, with the NVU register file, scalar unit, permute, and PWL approximation unit implemented and their verification in progress. NVU control, the memory fabric, and the compiler are specified and scheduled for the coming weeks. CI is in bring-up.

| Subsystem | Status (end of Week 3) |
|---|---|
| Software model — fixed-point core, PWL, golden engine models, performance model | **Complete** — 50 unit tests passing |
| Shared contracts — ISA v1.1, `npe_pkg.sv`, `interfaces.md`, `handshake_if.sv` | **Frozen** |
| MMU datapath — MAC, adder tree, PE, 5-stage pipeline | **Implemented**; PE unit-verified; full-matmul integration in Week 4 |
| NVU vector compute — ALU, reduce, multiply, shift | **Implemented & unit-verified** |
| NVU register file, scalar unit + scalar RF, permute, PWL unit | **Implemented**; verification in Week 4 |
| NVU control (microprogram controller) + NVU top | Scheduled Week 5 / Week 6 |
| Memory fabric — MIB/MMEM/NMEM, MRU/MWU, ICU, arbiter, permute | Specified; RTL Weeks 4–5 |
| Compiler — assembler, encoder program | ISA frozen; lowering Week 6 |
| Verification | 7 RTL unit tests passing; integration tier begins Week 4 |
| Continuous integration | In bring-up; lint-stage resolution in Week 4 |

---

## 2. Progress per team member

Each planned weekly target (per `plan.md`) is marked **Met**, **Partially met**, or **Delayed**, followed by what was actually shipped and, where relevant, why a target shifted. **No target was skipped outright** — delays are concentrated in the NVU control/integration track and CI bring-up, both rescheduled explicitly in §3.

### akhatgar — Architecture & software model

*Planned:* **W1** FP32 BERT-Base encoder reference producing reference tensors · **W2** bit-accurate fixed-point model and PWL coefficient generation, accuracy-checked · **W3** performance/cycle model reproducing the paper's throughput results, and contribute to this report.

| Wk | Status | Delivered |
|---|---|---|
| 1 | **Delayed → W4** | Published the NPE instruction set (`sw/docs/isa_spec.md`): the opcodes, the 256-bit (8×32-word) instruction encoding, and the full single-encoder program. This was the critical-path contract every RTL and verification workstream builds against, so it was prioritized ahead of the planned FP32 reference. The planned `bert_ref.py` is a software-only accuracy baseline, off the RTL critical path — re-sequenced to Week 4 (see §3). |
| 2 | **Met** | Global parameter set (`sw/sim/config.py`, mirrored by `npe_pkg.sv`); fixed-point arithmetic core (`fixed_point.py` — quantize/requantize/saturate, encoding the MMU-16-bit vs. NVU-32/64-bit convention) with tests; non-uniform PWL approximation in floating point (`pwl.py`, Algorithm 1) with per-function error-bound tests; ISA mirrored in code (`compiler/isa.py`, with an encode↔decode round-trip test); software-model section of `architecture_overview.md`. |
| 3 | **Met** | Bit-exact fixed-point PWL (`pwl_fixed.py`, Algorithms 1 & 2 in Q8.8 with the per-segment slope pre-folded so the hardware needs no divider); frozen coefficient tables (`gen_knot_tables.py` → `tables/{gelu,exp,rsqrt}.hex`, the single source the RTL PWL unit loads via `$readmemh`); per-operation functional golden models the cocotb tests compare against (`mmu_model.py`, `nvu_model.py`); analytical performance/cycle model (`perf_model.py`) anchored to the paper's throughput tables, with tests; golden-vector file-format spec (`golden_format.md`); ISA v1.1 (added a `COPY` opcode for lossless MMEM→MIB staging); fixed a PWL knot-table capacity off-by-one raised by sean.hua, with a regression test. **Software suite: 50 unit tests passing.** |

### j782yang — MMU & memory/control fabric

*Planned:* **W1** read the reference accelerator and paper §5, write the MMU + memory specifications, contribute the architecture-overview section · **W2** MAC, PE, and the MMU-top skeleton · **W3** the full five-stage MMU pipeline.

| Wk | Status | Delivered |
|---|---|---|
| 1 | **Met** | Authored the MMU and memory-control specification (`rtl/docs/mmu_memory_spec.md`) and the MMU/memory section of `architecture_overview.md`. |
| 2 | **Met** | Implemented the compute primitives — the multiply-accumulate unit (`mac.sv`), the log-depth adder tree (`adder_tree.sv`), and the processing element (`pe.sv`, 16 MACs + reduction) — and the MMU-top skeleton (`mmu_top.sv`). |
| 3 | **Met** | Implemented the full five-stage MMU pipeline (`mmu_pipeline.sv`: data selection → inner product → adder-tree reduction → accumulation → quantization to 16-bit MMEM outputs) behind a valid/ready command/MIB/MMEM boundary. The processing element is unit-verified bit-exact against the golden model; the full-pipeline matmul integration test is part of the Week-4 integration tier. |

### zsaghir — NVU core, shared contracts, and integration

*Planned:* **W1** repository, CI, and the module-interface contract · **W2** NVU-top, microprogram-controller, and vector-register-file skeletons compiling · **W3** PWL approximation unit working (GELU within the error bound) and the multi-port register file functional.

| Wk | Status | Delivered |
|---|---|---|
| 1 | **Partially met** | Set up the repository infrastructure and NVU core/top file stubs, the `CODEOWNERS` file, and the system-level section of `architecture_overview.md`. **Froze the module-interface contract:** `interfaces.md` (boundary connections and data widths), `npe_pkg.sv` (shared parameters + the ISA, mirroring `config.py`/`isa_spec.md`), and `handshake_if.sv` (the reusable ready/valid handshake). *Carried:* CI does not yet pass — `run_lint.sh` is drafted but the pipeline needs debugging (ownership of `run_unit.sh` transferred to guneet.matharu); the detailed NVU architecture write-up is deferred (more time spent understanding the NVU internals, jointly with sean.hua). |
| 2 | **Partially met** | Implemented the vector register file (`vrf.sv`, a 1R1W BRAM holding 32 registers per the paper). *Carried:* the NVU-top and microprogram-controller skeletons were intentionally deferred to first finalize the NVU internals and the microprogram-format specification — a prerequisite not listed under the original weekly deliverables. |
| 3 | **Partially met** | Implemented the **PWL approximation unit** (`pwl_unit.sv`): all three coefficient tables are loaded and held in memory, a control signal from the microprogram controller selects the active function, and Algorithms 1 & 2 are computed in a single clock cycle (clamp → priority-encode → interpolate → saturate) behind the ready/valid handshake. *Carried:* GELU-within-error-bound verification of the PWL unit, and functional testing of the register file, move to Week 4 (see §3). |

### sean.hua — NVU compute sub-blocks & coordination

*Planned:* **W1** progress tracking, the simulation environment, and the NVU compute-op list · **W2** NVU compute sub-blocks (ALU, shift, multiply) and the load/store-unit skeleton · **W3** reduction, min/max, compare, and permute blocks, and the scalar unit.

| Wk | Status | Delivered |
|---|---|---|
| 1 | **Met** | Created and now maintains the shared weekly progress log used to coordinate all five workstreams; added the NVU RTL stub files (`vcu_alu/mult/shift/reduce/permute`, `scu`, `srf`, `lsu`) and the end-to-end encoder test stub; opened GitLab issues for the compute blocks. |
| 2 | **Met** | Implemented the NVU vector compute sub-blocks: element-wise ALU (`vcu_alu.sv`, add/sub/min/max/compare), full-precision multiply (`vcu_mult.sv`), shift for scaling/requantization (`vcu_shift.sv`), and reduction (`vcu_reduce.sv`, sum/max). |
| 3 | **Met** | Implemented the permute block (`vcu_permute.sv`) and the scalar unit and scalar register file (`scu.sv`, `srf.sv`); migrated all NVU compute modules from local hardcoded parameters to the centralized `npe_pkg.sv` defaults (e.g. `W = MMEM_WIDTH`, `LANES = VRWIDTH/W`) once the shared package and interface contracts were finalized. min/max/compare were already provided by the ALU/reduce blocks, so only permute and the scalar unit remained to add. |

### guneet.matharu — Verification

*Planned:* **W1** select the verification framework and scaffold the golden-comparison harness · **W2** per-module unit-test harness with first tests passing · **W3** unit verification of the MMU and NVU compute operations against the reference.

| Wk | Status | Delivered |
|---|---|---|
| 1 | **Met** | Selected and validated the open-source toolchain (Verilator 5.032 + cocotb 1.9.2) that the team's CI runs on; implemented the core grader (`golden_compare.py` — compares RTL output to the software golden within an absolute LSB tolerance so the allowed fixed-point/PWL error doesn't cause false failures, with a self-test); scaffolded the cocotb harness with the first NVU tests (`test_vcu_alu`, `test_vcu_reduce`); authored the unit-test Makefile with portable (relative) RTL paths. |
| 2 | **Met** | Added `test_vcu_mult` and `test_vcu_shift`, and ran the full NVU compute set against sean.hua's RTL — all four blocks pass against the Python golden. Caught and fixed a port-name mismatch found during bring-up; extended the Makefile (per-test build directories to resolve Verilator target collisions, plus a path-with-spaces fix). Note: NVU RTL were stubs in W1, so first tests only passed once the blocks were implemented in W2 — a sequencing effect, not a scope change. |
| 3 | **Met** | Added the MMU primitive tests (`test_mac`, `test_pe`, `test_adder_tree`), with sizes/widths read from the DUT so the tests track `npe_pkg.sv` automatically; wired `run_unit.sh` (ownership received from zsaghir) to run all seven unit tests as one CI entry point. **All seven RTL unit tests pass** (four NVU compute blocks + three MMU primitives) on Verilator 5.032 / cocotb 1.9.2. *Flagged:* the CI pipeline is currently failing at the lint stage, though the unit stage itself is healthy locally; lint findings will be handed to zsaghir in Week 4. Verification of the Week-3 NVU permute and scalar blocks follows their implementation, in Week 4. |

---

## 3. Refinements to the plan

1. **Collaboration workflow.** Adopted a per-member weekly-branch model — pull `master` at the start of the week, develop on a personal branch, merge it into `master` when done — so each member's contributions are individually attributable in the history.
2. **Area and frequency estimates added to scope.** Per project goal #4, we will obtain area-resource and operating-frequency estimates via synthesis (Verilator lint for correctness; yosys / out-of-context Vivado for LUT/FF/DSP and Fmax). Physical-board deployment remains out of scope.
3. **ISA v1.1 — `COPY` opcode.** Added a lossless MMEM→MIB staging operation so the encoder can route a matmul result back as a matmul operand without an external-memory round-trip; not in the original plan.
4. **`bert_ref.py` re-sequenced** from Week 1 to Week 4, immediately ahead of the fixed-point reference and the golden-vector dump — a sequencing change, not a scope reduction.
5. **NVU control track rescheduled.** Finalizing the NVU internals and the microprogram-format specification first (a prerequisite not captured in the original weekly deliverables) shifts: PWL-unit / register-file verification, CI resolution, and the microprogram spec to **Week 4**; the microprogram-controller design to **Week 5**; and the NVU-top skeleton to **Week 6**.
6. **PWL table hardening.** A knot-capacity off-by-one in the fixed-point table builder (an *N*-segment table needs *N*+1 knots) was found in review and corrected with an explicit capacity assertion; the table format and all coefficient values are unchanged, so the RTL PWL unit is unaffected.
7. **CI bring-up.** The pipeline is mid-bring-up; the lint-stage failure and a runner timeout are targeted for Week 4 (zsaghir, with verification support from guneet.matharu).

---

## 4. Outlook — Weeks 4–7

Week 4 integrates the MMU with the memory read path (external memory → MIB → MMU → MMEM) and the NVU vector datapath, completes the FP32 and fixed-point BERT references so golden tensors exist for every stage, brings the deferred NVU verification (PWL unit, register file, permute, scalar unit) and the integration test tier online, and resolves CI. Weeks 5–6 add the microprogram controller and the three nonlinear functions (GELU, layer normalization, softmax), then wire the top level so a matmul → nonlinearity sequence runs end-to-end. By **Week 7 (Progress Report 2)** we target one full BERT-Base encoder running end-to-end in RTL simulation, output-matched to the software golden model, with the encoder cycle count recorded against the performance model.
