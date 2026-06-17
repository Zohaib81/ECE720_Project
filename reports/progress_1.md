# Progress Report 1 — NPE Overlay Processor

**Course:** ECE 493 / ECE 720 — Machine Learning Hardware Systems
**Project:** Replicating *NPE: An FPGA-based Overlay Processor for Natural Language Processing* (Khan et al., FPGA '21, arXiv:2104.06535)
**Team (GitLab):** akhatgar · guneet.matharu · j782yang · sean.hua · zsaghir
**Reporting period:** Weeks 1–3 (Jun 7 – Jun 21, 2026)
**Repository:** https://git.uwaterloo.ca/ece493-s26/projects/team-15

---

## 1. Overview

NPE is a software-programmable *overlay* processor for transformer (BERT) inference. Its distinguishing idea is that every nonlinear function in the network — softmax, layer normalization, and GELU — is evaluated on a single **unified piecewise-linear (PWL) approximation** datapath rather than a dedicated hardware block per function, which is what lets one fixed hardware design run different networks by changing only its instruction stream and coefficient tables. The accelerator has two compute engines: a **Matrix Multiply Unit (MMU)** built from a parameterized array of multiply-accumulate processing elements, and the **Nonlinear Vector Unit (NVU)**, the paper's key contribution, which hosts the PWL unit alongside generic vector/scalar operations.

Our objective is to reproduce the paper's results through (a) a bit-accurate functional **and** performance software model of NPE and (b) a SystemVerilog RTL implementation validated in simulation against that model, driven end-to-end by a BERT encoder workload. The software model serves as the *golden reference*: the RTL is considered correct when its outputs match the model bit-for-bit within the fixed-point and approximation error bounds.

**Status at the end of Week 3.** The software model (functional + performance) is complete and unit-tested. Both compute engines now exist in RTL — the full five-stage MMU pipeline and the NVU's vector datapath including the PWL approximation unit — and each has been verified at the unit level against the software golden model using cocotb + Verilator. The instruction-set, module-interface, and microprogram contracts that allow the five workstreams to proceed in parallel are frozen, and integration of the first datapath subpath has begun.

**Implementation status at a glance:**

| Subsystem | Status (end of Week 3) |
|---|---|
| Software model — fixed-point core, PWL, golden engine models, performance model | **Complete**, 50 unit tests passing |
| Instruction set & contracts (ISA, interfaces, microprogram format) | **Frozen** (ISA v1.1) |
| MMU datapath (MAC → adder tree → PE → 5-stage pipeline) | **Implemented & unit-verified** |
| NVU datapath (vector ALU/reduce/mult/shift/permute, scalar unit, register file, PWL unit) | **Implemented & unit-verified** |
| NVU control (microprogram controller, NVU top) | In progress (Week 5) |
| Memory fabric (MIB/MMEM/NMEM, MRU/MWU, ICU, arbiter) | Specified; first modules in Week 4 |
| Compiler (assembler, encoder program) | ISA frozen; lowering in Week 6 |
| Verification | Unit harness complete; integration tests begin Week 4 |

---

## 2. Progress by team member

### akhatgar — Architecture & software model
Designed and froze the NPE instruction set (`sw/docs/isa_spec.md`): a coarse-grained, domain-specific ISA in which one instruction is a whole matrix or vector operation (MATMUL, SOFTMAX, LAYERNORM, GELU, LOAD/STORE). The paper specifies neither an encoding nor a compiler, so both were designed from the architecture description; the ISA was extended to v1.1 with a `COPY` opcode after the encoder dataflow showed a need to re-stage MMU outputs as MMU inputs without an external-memory round-trip. Built the software golden model end-to-end: the global parameter set (`config.py`), the fixed-point arithmetic core (`fixed_point.py` — quantize/requantize/saturate, encoding the convention that the MMU emits 16-bit while nonlinear intermediates widen to 32/64-bit), non-uniform PWL approximation in both float and bit-exact fixed point (`pwl.py`, `pwl_fixed.py`, implementing Algorithms 1–2 with the per-segment slope pre-folded so the hardware needs no divider), the frozen GELU/exp/rsqrt coefficient tables (`tables/*.hex`, the single source loaded by both the model and the RTL), the per-operation functional models the unit tests compare against (`mmu_model.py`, `nvu_model.py`), the analytical performance/cycle model (`perf_model.py`), and the golden-vector file-format specification. The software suite currently has **50 passing unit tests**.

### zsaghir — NVU core, shared contracts, and integration
Owns the cross-cutting RTL contracts that let the team build in parallel, plus the NVU core. Established the repository infrastructure (CI pipeline, `CODEOWNERS`, lint/test scripts) and authored `npe_pkg.sv` — the single SystemVerilog source of parameters and opcodes, mirrored from the software `config.py`/`isa_spec.md` and extended with the widths discovered during bring-up (`SREG_W`, `NUM_SREGS`, `ELEM_W`, `ACC_W`, `PWL_MEM_DEPTH`). Defined the latency-insensitive `handshake_if.sv` valid/ready interface used on every module boundary, documented every boundary in `interfaces.md`, and wrote the microprogram-format specification. Implemented the vector register file (`vrf.sv`) and the **PWL approximation unit** (`pwl_unit.sv`), which loads the three coefficient tables into memory, selects one under control of the microprogram controller, and evaluates Algorithms 1–2 with a valid/ready handshake and 1-cycle latency. Authored the system-level section of the architecture overview.

### j782yang — MMU & memory fabric
Implemented the MMU compute primitives — the multiply-accumulate unit, the log-depth adder tree, and the processing element (16 MACs + reduction) — and the **full five-stage MMU pipeline** (`mmu_pipeline.sv`, `mmu_top.sv`): data selection, inner product, adder-tree reduction, accumulation, and quantization to 16-bit MMEM outputs, exposed through a valid/ready command/MIB/MMEM boundary with an error path and debug status. Authored a thorough 232-line MMU/memory specification (`rtl/docs/mmu_memory_spec.md`) covering the pipeline, PE/MAC structure, the memory fabric (MRU/MWU, MIB/MMEM/NMEM, arbiter, data permutation, ICU), and the simulation external-memory model, including every provisional interface assumption for later reconciliation against the frozen contracts. Wrote the MMU section of the architecture overview.

### sean.hua — NVU sub-blocks & coordination
Implemented the NVU vector compute sub-blocks — element-wise ALU (add/sub/min/max/compare), multiply (full-precision product), shift (scaling and requantization), reduction (sum/max), and permute — together with the scalar compute unit and scalar register file (`scu.sv`, `srf.sv`), all aligned to the `npe_pkg` parameter defaults (e.g. `W = MMEM_WIDTH`, `LANES = VRWIDTH/W`). Maintains the team's weekly progress log and coordinates status across the five workstreams. While bringing up the PWL unit, identified a knot-table capacity off-by-one in the software table builder (resolved this week; see §5).

### guneet.matharu — Verification
Stood up the RTL verification toolchain (Verilator 5.032 + cocotb 1.9.2) and built the golden-vs-RTL comparison harness (`golden_compare.py`) with absolute-tolerance support and a self-test. Implemented cocotb unit tests for the NVU compute blocks (ALU across all six operations, reduction for sum/max, full-precision multiply, and shift across all shift amounts) and the MMU primitives (MAC, adder tree, PE), each driven from Python and checked against the software golden model, with a unified Makefile and the `run_unit.sh` entry point wired into CI. All implemented unit tests pass against the RTL.

---

## 3. Milestone status (project start to date)

| Week | Planned milestone | Status | Justification |
|---|---|---|---|
| **W1** (Jun 7) | Repo, toolchain, CI; interface & microarchitecture specs drafted; FP32 BERT reference producing golden tensors; verification framework selected | **Met, except the FP32 BERT reference** | Repository, CI, toolchain, the ISA, and the verification framework all landed. The FP32 BERT reference (`bert_ref.py`) was deliberately **re-sequenced to Week 4** — it is a software-only accuracy baseline that is not on the RTL critical path, so the fixed-point PWL and the per-operation golden models (which *do* unblock RTL unit testing) were prioritized ahead of it. |
| **W2** (Jun 14) | Interfaces/microarchitecture locked; bit-accurate fixed-point model with accuracy check; PWL coefficient generation; RTL skeletons lint-clean; first unit tests (MAC, ALU) passing | **Met** | `npe_pkg`/`handshake_if`/`interfaces.md` frozen; fixed-point core, float and fixed PWL, and the coefficient tables completed and accuracy-checked; MAC/PE/adder-tree and VCU unit tests passing in cocotb/Verilator. |
| **W3** (Jun 21) | MMU computes a correct matrix multiply (unit-verified); PWL unit evaluates GELU within the error bound; performance model reproduces NVU throughput results | **On track** | The five-stage MMU pipeline and the PWL unit are implemented and unit-verified against the golden model; the performance model is complete. The MMU + memory subpath integration (external memory → MIB → MMU → MMEM) is in progress for end of week. |

No milestones were skipped.

---

## 4. Verification status

Verification follows the golden-model methodology: the software model is the trusted reference, and each RTL module is checked against it rather than against a hand-written expected value. cocotb drives each SystemVerilog module from Python so the testbench can call the same golden function the model uses, and Verilator runs the simulation. As of Week 3 the **unit tier is complete for every implemented compute block** — the MMU primitives (MAC, adder tree, PE) and the NVU vector blocks (ALU, reduce, multiply, shift) all pass against the golden model, alongside 50 pure-software model tests. The **integration tier** (MMU + memory subpath, then the NVU functions, then the top level) begins in Week 4, and the **end-to-end tier** (a full encoder, every intermediate tensor compared to the golden dump, with recorded cycle counts) is targeted for Week 7. This staged structure also lets us localize bugs quickly — for example, the PWL table issue in §5 was caught at the boundary between the model and the unit under bring-up, before it could reach integration.

---

## 5. Refinements to the plan (next phase)

1. **Collaboration workflow.** The team adopted a per-member weekly-branch model: pull `master` at the start of the week, develop on a personal branch, and merge it into `master` when the week's work is done. This keeps every member's contributions individually attributable in the history.
2. **Area and frequency estimates added to scope.** Following project goal #4, we will obtain FPGA/ASIC area-resource and operating-frequency estimates through synthesis (Verilator lint for correctness, and yosys / out-of-context Vivado for LUT/FF/DSP utilization and Fmax). Physical-board deployment remains out of scope, consistent with the course requirements.
3. **ISA v1.1 — `COPY` opcode.** A lossless MMEM→MIB staging operation was added so the encoder can route a matmul result back as a matmul operand without an external-memory round-trip.
4. **`bert_ref.py` re-sequenced from Week 1 to Week 4**, immediately ahead of the fixed-point reference and the golden-vector dump. This is a sequencing change, not a scope reduction.
5. **PWL table hardening.** A capacity off-by-one in the fixed-point table builder (an *N*-segment table requires *N*+1 knots) was found in review and corrected with an explicit capacity assertion. The on-disk table format and all coefficient values are unchanged, so the RTL PWL unit and the frozen `.hex` tables are unaffected.

---

## 6. Outlook — Weeks 4–7

Week 4 brings the MMU and the memory read path together (external memory → MIB → MMU → MMEM) and integrates the NVU vector datapath, with the FP32 and fixed-point BERT references completed so that golden tensors exist for every stage. Weeks 5–6 add the NVU microprogram controller and the three nonlinear functions (GELU, layer normalization, softmax), then wire the top level so a matmul → nonlinearity sequence runs end-to-end. By **Week 7 (Progress Report 2)** we target one full BERT-Base encoder running end-to-end in RTL simulation, output-matched to the software golden model, with the encoder cycle count recorded against the performance model.
