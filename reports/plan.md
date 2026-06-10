# Project Plan & Weekly Milestones

**Course:** ECE 720 — Machine Learning Accelerator Design
**Selected Paper:** *NPE: An FPGA-based Overlay Processor for Natural Language Processing*, Khan et al., FPGA ’21 (arXiv:2104.06535)
**Team:** akhatgar, guneet.matharu, j782yang, sean.hua, zsaghir

-----

## 1. Project Overview

NPE is a software-programmable overlay processor for transformer (BERT) inference. Unlike accelerators that implement a dedicated hardware block for each nonlinear function (e.g., FTRANS, OPTIMUS, A³; §2), NPE computes every nonlinearity — softmax, layer normalization, and GELU — through a single **unified piecewise-linear (PWL) approximation** datapath combined with generic vector operations (§4.1.2). Its two compute engines are a **Matrix Multiply Unit (MMU)** built from a 2,048-multiplier PE array (§5.3) and a **Nonlinear Vector Unit (NVU)**, the paper’s key novel contribution (§6).

Our objective is to **replicate the paper’s results in simulation**. Consistent with the course’s role definitions, this project is **simulation-only**: we build (a) a functional and performance software model of NPE and (b) a SystemVerilog RTL model validated in an RTL simulator, driven by an end-to-end BERT workload. We do not target physical FPGA deployment. Resource-utilization and power figures reported in the paper (Tables 5–7) are used for context and comparison; the metrics we reproduce are throughput, cycle-accurate inference time, and end-to-end accuracy.

**Primary target:** NPE with a 16-bit MMU and NVU-512 (and/or NVU-1024) running one full BERT-Base encoder at sequence lengths 64 and 128, end-to-end in RTL simulation, output-matched to the software model. **Secondary (schedule permitting):** the 8-bit MMU path, additional NVU widths, the full 12-encoder loop, and a broader reproduction of Tables 3–4 and Figures 5–6. As an optional extension, we may demonstrate the paper’s extensibility claim (§9) by adding a nonlinear function the paper never implemented (e.g., SiLU/Swish or streaming softmax) using only new microcode and PWL coefficients, with no RTL changes.

-----

## 2. Project Components & Tasks (*What will be done*)

The work divides into four areas that mirror the course roles.

**A. Software functional + performance simulator (Architecture).** A bit-accurate Python model of NPE: an FP32 and a fixed-point BERT-Base encoder reference (8/16-bit for matrix multiply, 16/32/64-bit for nonlinear intermediates per §4.1.3, §5.4); non-uniform PWL coefficient generation for GELU, the exponential, and the reciprocal-square-root using the interpolation method of Algorithm 1; an instruction-stream compiler that converts the encoder computation (Table 1) into the processor’s instruction sequence; and a cycle model that reproduces the paper’s throughput and inference-time results.

**B. RTL implementation (Hardware).** Synthesizable SystemVerilog, parameterized and validated in RTL simulation:

- **MMU** — PE array (16-MAC PEs), adder-tree reduction, accumulation, and quantization across the paper’s five pipeline stages (§5.3), with 8/16-bit multiply support.
- **Memory & control fabric** — memory read/write units, MMU input buffer and scratchpad (MIB, MMEM), the NVU scratchpad (NMEM) implemented as multi-bank single-port memory with data-permutation logic for strided/indexed access (§6.3), and the instruction control unit (ICU).
- **NVU** — microprogram controller (VLIW bundle dispatch, §6.1), multi-port vector register file (§6.2), vector and scalar compute units with multi-precision support and the PWL approximation unit (segment lookup via priority encoder, §4.2.2), and the load/store unit (§6.4).

**C. Verification.** Unit testbenches per module, integration tests across subpaths, and a golden-model comparison harness that checks RTL output against the software reference within the fixed-point and approximation error bounds, with accuracy and coverage reporting.

**D. End-to-end workload bring-up.** Driving a complete BERT-Base encoder — multi-head attention, layer normalization, feed-forward/GELU — through RTL simulation using the compiled instruction stream, confirming the output matches the software golden model, and extracting cycle counts and inference-time figures.

-----

## 3. Responsibilities (*Who will do it*)

|Member            |Role                            |Primary responsibilities                                                                                                                                                        |
|------------------|--------------------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
|**akhatgar**      |Architect                       |Software functional + performance simulator; BERT reference, fixed-point and PWL coefficient modeling; instruction-stream compiler; results analysis; compiling the final report|
|**guneet.matharu**|Verification Engineer           |Unit and integration testbenches; golden-vs-RTL comparison harness; accuracy, error, and coverage analysis; software model support                                              |
|**j782yang**      |Hardware Engineer               |MMU RTL (PE/MAC array, adder tree, accumulation, quantization) and the memory & control fabric (MRU, MWU, MIB, MMEM, NMEM, ICU)                                                 |
|**zsaghir**       |Hardware Engineer               |NVU RTL: microprogram controller, vector register file, vector/scalar compute units, the PWL approximation unit, and top-level RTL integration                                  |
|**sean.hua**      |Workload Bring-up & Coordination|End-to-end encoder bring-up in RTL simulation; contained NVU sub-blocks in early weeks; team progress tracking and timeline coordination                                        |

Integration and the final paper are shared across the team. sean.hua additionally maintains the team’s progress log and confirms weekly that each deliverable is on track, which supports the workload bring-up effort since it depends on the completion status of every module.

-----

## 4. Weekly Milestones (*When will it be done*)

Deliverables are targeted for the **Sunday** of each week. Course checkpoints are marked.

|Week|Dates (Sun)|Milestone / Deliverable                                                                                                                                                                                                                                        |
|----|-----------|---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
|1   |Jun 7      |Repository, simulation toolchain, and CI set up; module interfaces and microarchitecture specifications drafted; FP32 BERT-Base encoder reference producing golden tensors; verification framework selected.                                                   |
|2   |Jun 14     |Interfaces and microarchitecture specs locked; bit-accurate fixed-point software model passing the accuracy check; PWL coefficient generation for GELU/exp/rsqrt; all RTL module skeletons compiling and linting in CI; first unit tests (PE MAC, ALU) passing.|
|3   |Jun 21     |**Progress Report 1 (due Fri Jun 19).** MMU computes a correct matrix multiply in simulation (unit-verified); PWL approximation unit evaluates GELU within the error bound; performance model reproduces the NVU throughput results (Table 3).                 |
|4   |Jun 28     |MMU + memory subpath integrated and verified; NVU intra-unit datapath integrated; GELU runs end-to-end through the PWL unit in RTL simulation, matched to golden.                                                                                              |
|5   |Jul 5      |GELU and layer normalization fully working in RTL (unit + integration verified); memory subsystem and ICU complete; software performance model reproduces the inference-time/overhead curves (Figures 5–6).                                                    |
|6   |Jul 12     |All three nonlinearities (incl. softmax with matmul-overlap scheduling, §7.2.1) verified in the NVU; full instruction-stream compiler complete; top-level design runs a matmul→nonlinearity sequence end-to-end in simulation.                                 |
|7   |Jul 19     |**Progress Report 2 (due Fri Jul 17).** One full BERT-Base encoder runs end-to-end in RTL simulation; output matches the software golden model within the accuracy target; encoder cycle count recorded against the performance model.                         |
|8   |Jul 26     |End-to-end inference time and throughput measured in simulation and compared to the paper (and to CPU/GPU/FTRANS via the cycle model); verification, coverage, and accuracy results compiled.                                                                  |
|9   |Aug 2      |Optional extension (new nonlinearity via microcode/coefficients only) demonstrated; code base frozen and tagged for reproducibility; poster and final paper draft complete.                                                                                    |

**Remaining course deliverables:** poster session — last week of classes (TBD); final paper and code base — last day of exams.

-----

## 5. Per-Member Weekly Timeline (*Who does what, by when*)

The tables below break the milestones down by team member. Each entry is the task that member aims to complete by the **Sunday** of that week. Roles: **akhatgar** — software simulator/architecture; **guneet.matharu** — verification; **j782yang** — MMU and memory hardware; **zsaghir** — NVU hardware and integration; **sean.hua** — workload bring-up and team coordination.

### akhatgar — Software simulator & architecture

|Week      |Target by Sunday                                                                                                  |
|----------|------------------------------------------------------------------------------------------------------------------|
|1 (Jun 7) |FP32 BERT-Base encoder reference running and producing reference tensors.                                         |
|2 (Jun 14)|Bit-accurate fixed-point model and PWL coefficient generation (GELU/exp/rsqrt) complete and accuracy-checked.     |
|3 (Jun 21)|Performance/cycle model reproducing the paper’s NVU throughput results (Table 3); contribute to Progress Report 1.|
|4 (Jun 28)|Instruction-stream generation for the GELU operation.                                                             |
|5 (Jul 5) |Full-encoder performance model reproducing the inference-time/overhead curves (Figures 5–6).                      |
|6 (Jul 12)|Instruction-stream compiler for the complete encoder finished.                                                    |
|7 (Jul 19)|Supply and debug the end-to-end instruction stream and reference tensors for bring-up; compile Progress Report 2. |
|8 (Jul 26)|Inference-time and throughput comparison vs CPU/GPU/FTRANS.                                                       |
|9 (Aug 2) |Optional extension (new nonlinearity) and final paper compilation.                                                |

### guneet.matharu — Verification

|Week      |Target by Sunday                                                                  |
|----------|----------------------------------------------------------------------------------|
|1 (Jun 7) |Verification framework selected and golden-comparison harness scaffolded.         |
|2 (Jun 14)|Per-module unit-test harness wired to reference vectors; first unit tests passing.|
|3 (Jun 21)|Unit verification of the MMU and the NVU compute operations against the reference.|
|4 (Jun 28)|Integration tests for the MMU+memory subpath and the GELU path.                   |
|5 (Jul 5) |Per-function verification (GELU, layer normalization) across data types.          |
|6 (Jul 12)|Top-level integration test scaffolding; coverage tracking.                        |
|7 (Jul 19)|End-to-end encoder regression and accuracy sign-off vs the reference.             |
|8 (Jul 26)|Full verification, coverage, and accuracy report.                                 |
|9 (Aug 2) |Reproducibility check from a clean checkout; final result tables.                 |

### j782yang — MMU & memory hardware

|Week      |Target by Sunday                                                                                         |
|----------|---------------------------------------------------------------------------------------------------------|
|1 (Jun 7) |RTL simulation toolchain set up; MMU and memory-subsystem specification drafted.                         |
|2 (Jun 14)|Processing-element (MAC array + adder tree) and MMU skeleton compiling and linting.                      |
|3 (Jun 21)|Full five-stage MMU pipeline computing a correct matrix multiply in simulation.                          |
|4 (Jun 28)|Memory read path integrated (external memory → input buffer → MMU → scratchpad).                         |
|5 (Jul 5) |Memory subsystem complete (banked scratchpad, data permutation, write unit) and instruction-control unit.|
|6 (Jul 12)|Full top-level design wired together (MMU + memory + NVU + control).                                     |
|7 (Jul 19)|Resolve integration and memory-sequencing issues during bring-up.                                        |
|8 (Jul 26)|Run secondary configurations (8-bit MMU / additional NVU widths) if on schedule.                         |
|9 (Aug 2) |Freeze and tag the code base; archive build artifacts.                                                   |

### zsaghir — NVU hardware & integration

|Week      |Target by Sunday                                                                                  |
|----------|--------------------------------------------------------------------------------------------------|
|1 (Jun 7) |Repository, CI, and module-interface contract drafted.                                            |
|2 (Jun 14)|NVU top, microprogram controller, and vector register file skeletons compiling.                   |
|3 (Jun 21)|PWL approximation unit working (GELU within the error bound); multi-port register file functional.|
|4 (Jun 28)|NVU intra-unit datapath integrated; GELU running through the unit in simulation.                  |
|5 (Jul 5) |Microprograms for GELU and layer normalization working in RTL.                                    |
|6 (Jul 12)|Softmax microprogram (with matmul-overlap scheduling) and full NVU top-level integration.         |
|7 (Jul 19)|Fix top-level integration issues so the full encoder runs.                                        |
|8 (Jul 26)|Support secondary-configuration runs; assist results collection.                                  |
|9 (Aug 2) |Optional extension support; tag final code base.                                                  |

### sean.hua — Workload bring-up & coordination

|Week      |Target by Sunday                                                                                    |
|----------|----------------------------------------------------------------------------------------------------|
|1 (Jun 7) |Progress-tracking set up; verification/simulation environment ready; NVU compute-op list enumerated.|
|2 (Jun 14)|NVU compute sub-blocks (ALU, shift, multiply) and load/store unit skeletons.                        |
|3 (Jun 21)|Reduction, min/max, compare, and permute compute blocks; scalar unit.                               |
|4 (Jun 28)|Finish NVU sub-blocks; support MMU and NVU integration.                                             |
|5 (Jul 5) |Layer-normalization and softmax building blocks; scalar/vector concurrency.                         |
|6 (Jul 12)|Complete softmax sub-blocks; assist top-level integration and coverage.                             |
|7 (Jul 19)|Drive the end-to-end encoder bring-up in RTL simulation against the reference.                      |
|8 (Jul 26)|Regression cleanup; assemble per-function cycle results.                                            |
|9 (Aug 2) |Final timeline reconciliation; confirm all deliverables are in the repository.                      |

Throughout the term, sean.hua additionally coordinates weekly progress tracking, and all members contribute to integration and the final paper.

-----

## 6. Risks & Contingencies

The full 2,048-multiplier MMU is large for RTL simulation; the PE count is parameterized so it can be scaled down for simulation while the software model retains the paper’s configuration for results comparison. Softmax has the highest throughput requirement (Table 2) but accounts for a small fraction of total cycles, and we relax it through overlap with independent matrix multiplies (§7.2.1); residual overhead is acceptable. If end-to-end bring-up runs late, the primary deliverable remains a single encoder at sequence length 64/128 rather than the full 12-encoder loop. Module interfaces use latency-insensitive handshakes and are verified against the software golden model from Week 2, allowing modules to be developed and tested independently before integration.

-----

## 7. Weekly Revision Log

This plan is a living guideline, reviewed and refined at the end of each week. The entries below record status against the milestones above and any refinements; they do not alter the original milestone table.

**Week 1 (Jun 7) — done.** Repository organized into the prescribed `rtl/` / `sw/` / `testing/` / `reports/` structure; CI, `.gitignore`, and `CODEOWNERS` in place. ISA v1 specified (`sw/docs/isa_spec.md`). System-architecture overview drafted. Each member established their area on a branch — foundation stubs, the MMU/memory specification, NVU core stubs, and the verification harness with first cocotb tests.

**Week 2 (Jun 14) — in progress.**
- *Software (akhatgar):* the fixed-point core (quantize/requantize/saturate), non-uniform PWL coefficient generation for GELU/exp/rsqrt, the global parameter set, and the Python ISA mirror have landed and are unit-tested (13 tests passing); the software-model section of the architecture overview is written.
- *Refinement — area/frequency estimates added to scope.* Per project goal #4, we will obtain **FPGA/ASIC area-resource and operating-frequency estimates** through synthesis (Vivado/Quartus/VTR or OpenROAD); physical-board deployment remains out of scope. This supplements the earlier "simulation-only" framing, which referred specifically to deployment.
- *Refinement — branch integration.* Week-1 work currently lives on per-member branches; merging the shared RTL foundation (`npe_pkg.sv`, `handshake_if.sv`, the interface contract) into `master` early this week is a prerequisite for parallel RTL development and is the immediate coordination priority.
- *Next:* RTL foundation merged and skeletons linting in CI; MAC/PE and the first NVU compute blocks (ALU, reduction, multiply, shift) implemented and unit-tested against the golden model; fixed-point BERT-Base reference begun.