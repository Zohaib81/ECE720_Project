# Progress Report 1

**Course:** ECE 493 / ECE 720 — Machine Learning Hardware Systems
**Paper:** *NPE: An FPGA-based Overlay Processor for Natural Language Processing*, Khan et al., FPGA '21 (arXiv:2104.06535)
**Team:** akhatgar, guneet.matharu, j782yang, sean.hua, zsaghir
**Reporting period:** Weeks 1–3 (Jun 7 – Jun 21)

---

## 1. Progress per team member

**akhatgar — Architecture / software model.**
Specified the NPE instruction set (`sw/docs/isa_spec.md`), later extended to v1.1 with a `COPY` opcode for lossless MMEM→MIB staging. Implemented the software golden model: global parameters (`config.py`), the fixed-point core (`fixed_point.py`), float and fixed-point non-uniform PWL approximation (`pwl.py`, `pwl_fixed.py`) with the frozen knot tables for GELU/exp/rsqrt (`tables/*.hex`, loaded by the RTL via `$readmemh`), the MMU and NVU functional golden models (`mmu_model.py`, `nvu_model.py`), the analytical performance/cycle model (`perf_model.py`), and the golden-vector format spec (`golden_format.md`). Mirrored the ISA in code (`compiler/isa.py`). 50 software unit tests passing. Also consolidated the team's per-branch Week-1 work onto `master`.

**zsaghir — NVU hardware, contracts, integration.**
Established repository infrastructure (CI pipeline, `CODEOWNERS`, lint/test scripts) and the shared RTL contracts: `npe_pkg.sv` (parameters mirrored from `config.py`/`isa_spec.md`, plus `SREG_W`, `NUM_SREGS`, `ELEM_W`, `ACC_W`, `PWL_MEM_DEPTH`), the `handshake_if.sv` valid/ready interface, `interfaces.md`, and `microprog_spec.md`. Implemented the vector register file (`vrf.sv`) and the PWL approximation unit (`pwl_unit.sv`), which loads the three coefficient tables and performs Algorithms 1–2 from the paper with a valid/ready handshake and 1-cycle latency. Authored the system-level section of the architecture overview.

**j782yang — MMU & memory hardware.**
Implemented the MMU compute primitives (`mac.sv`, `adder_tree.sv`, `pe.sv`) and the full five-stage MMU pipeline (`mmu_pipeline.sv`, `mmu_top.sv`: data selection → inner product → adder-tree reduction → accumulation → quantize-to-16-bit), with a valid/ready command/MIB/MMEM boundary. Authored the 232-line MMU/memory specification (`rtl/docs/mmu_memory_spec.md`) documenting the pipeline, PE/MAC structure, the memory fabric (MRU/MWU, MIB/MMEM/NMEM, arbiter, data-permute, ICU), and the external-memory model. Wrote the MMU section of the architecture overview.

**sean.hua — NVU sub-blocks & coordination.**
Implemented the NVU compute sub-blocks (`vcu_alu.sv`, `vcu_mult.sv`, `vcu_shift.sv`, `vcu_reduce.sv`, `vcu_permute.sv`) and the scalar unit and scalar register file (`scu.sv`, `srf.sv`), aligned to `npe_pkg` parameter defaults. Maintains the weekly progress log and coordinates the team's status. During pwl_unit bring-up, identified a knot-table capacity off-by-one in the software PWL table builder (addressed this week, see §3).

**guneet.matharu — Verification.**
Set up the RTL verification toolchain (Verilator 5.032 + cocotb 1.9.2) and built the golden-vs-RTL comparison harness (`golden_compare.py`) with absolute-tolerance support. Implemented cocotb unit tests for the NVU sub-blocks (ALU, reduce, mult, shift) and the MMU primitives (MAC, adder tree, PE), with a unified Makefile, and wired `run_unit.sh` to run the full unit suite. All implemented unit tests passing against the RTL.

---

## 2. Milestone status vs. the plan

| Plan milestone (week) | Status | Note |
|---|---|---|
| W1 — repo, toolchain, CI; interface/microarch specs drafted; FP32 BERT reference; verification framework | **Met**, except the FP32 BERT reference | Repo/CI/toolchain, ISA, and the verification framework landed. The FP32 BERT reference (`bert_ref.py`) was **re-sequenced to Week 4** (see §3) — it is a software-only accuracy baseline and not on the RTL critical path, so the fixed-point PWL + golden models were prioritized to unblock unit testing. |
| W2 — interfaces/microarch locked; bit-accurate fixed-point model + accuracy check; PWL coefficient generation; RTL skeletons lint-clean; first unit tests (MAC, ALU) | **Met** | `npe_pkg`/`handshake_if`/`interfaces.md` locked; `fixed_point.py`, `pwl.py`, `pwl_fixed.py` + knot tables complete and accuracy-checked; VCU + MAC/PE/adder-tree unit tests passing. |
| W3 — MMU matmul unit-verified; PWL unit evaluates GELU within bound; performance model reproduces NVU throughput (Table 3) | **On track** | Five-stage MMU pipeline and `pwl_unit.sv` implemented and unit-tested against the golden model; performance model complete. MMU+memory subpath integration (MRU→MIB→MMU→MMEM) is in progress for end of week. |

No milestones were skipped.

---

## 3. Refinements to the plan (next phase)

1. **Branch/merge workflow.** The team adopted a per-member weekly-branch model: each member pulls `master` at the start of the week and merges their own branch into `master` when their work is done, preserving individual commit attribution (a graded criterion). This replaced the earlier ambiguity around who merges.
2. **Area/frequency estimates added to scope.** Per project goal #4, we will obtain FPGA/ASIC area-resource and operating-frequency estimates via synthesis (Verilator lint for correctness; yosys / out-of-context Vivado for LUT/FF/DSP and Fmax). Physical-board deployment remains out of scope.
3. **ISA v1.1 — `COPY` opcode.** Added a lossless MMEM→MIB copy so matmul outputs can be re-staged as matmul inputs without an external-memory round-trip; needed by the encoder instruction sequence.
4. **`bert_ref.py` re-sequenced to Week 4**, immediately ahead of the fixed-point reference and the golden-vector dump. This is a sequencing change, not a scope reduction.
5. **PWL table hardening.** A knot-capacity off-by-one in the fixed-point table builder (an `N`-segment table needs `N+1` knots) was found in review and corrected with an explicit capacity assertion; the on-disk table format and all coefficient values are unchanged, so the RTL `pwl_unit.sv` is unaffected.

---

*Repository:* https://git.uwaterloo.ca/ece493-s26/projects/team-15
