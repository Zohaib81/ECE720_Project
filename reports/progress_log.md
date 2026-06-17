<!--
File: docs/progress_log.md
Owner: sean.hua
Purpose: short friendly weekly notes
Depends on: -
Integration: -
Tested by: -
Tools: -
-->

# Progress Log

Short weekly notes, newest on top. Detailed task state lives in GitLab issues/board.
## Week 2
Done:
- zsaghir:
  - Completed npe_pkg.sv (includes shared parameters, ISA definitions), mirrored config.py and isa_spec.md
  - Completed vector register file `vrf.sv`
- akhatgar:
  - Bumped the ISA to v1.1 — added the COPY opcode (lossless MMEM→MIB staging, so matmul outputs can route back to matmul inputs) and a softmax scratch-tile note; updated both isa_spec.md and compiler/isa.py.
  - Implemented fixed-point PWL evaluation (sw/sim/pwl_fixed.py) and the knot-table generator (gen_knot_tables.py); generated gelu.hex, exp.hex, rsqrt.hex — these are the tables the RTL pwl_unit.sv loads via $readmemh.
  - Wrote the MMU and NVU functional golden models (mmu_model.py, nvu_model.py) — the per-op references the unit tests compare RTL against — plus test_models.py.
  - Wrote the analytical performance/cycle model (perf_model.py) with test_perf_model.py, anchored to the paper's throughput tables.
  - Added the golden-vector file-format spec (sw/docs/golden_format.md).
  - All 44 software tests passing.
  - Merged the six outstanding branches into master (Zobe's npe_pkg.sv/handshake_if.sv + CI/CODEOWNERS, Nola's MMU spec + stubs, Sean's implemented VCU blocks, Guneet's test harness) — no conflicts; everyone's commits now show on master.
  - Fixed the CI pipeline paths (scripts/ → testing/scripts/) so the pipeline can actually run.
- guneet.matharu:
  - Implemented cocotb testbenches:
    - test_vcu_mult.py
    - test_vcu_shift.py
- Updated testing/unit/Makefile
  - added:
    - TEST=mult
    - TEST=shift
  - fixed Verilator build conflicts
  - fixed RTL path portability issue
- Fixed test_vcu_shift.py RTL interface mismatch:
  - amt → shamt
  - a → vin
- Verified all current NVU RTL implementations pass:
  - vcu_alu
  - vcu_reduce
  - vcu_mult
  - vcu_shift
- j782yang:
  - Completed the MMU compute primitives
    - `mac.sv`
    - `adder_tree.sv`
    - `pe.sv`
  - Wrote provisional mmu_top.sv:
    - valid/ready skeleton
    - cmd / mib / mmem / done boundaries
    - MATMUL + dst==MMEM checking
    - debug status payload
  - Updated rtl/docs/mmu_memory_spec.md:
    - added a "Week 2 Constraints" section that records:
      - provisional interfaces
      - datapath width assumptions
      - instruction ordering
      - fixed-point assumptions
  - Verilator lint status:
    - adder_tree.sv clean
    - mmu_top.sv clean
    - mac.sv / pe.sv compile only against local provisional package definitions
- sean.hua:
  - Implemented the following NVU sub-blocks: 
    - `vcu_alu.sv`
    - `vcu_reduce.sv`
    - `vcu_mult.sv`
    - `vcu_shift.sv`

Still going:
- zsaghir:
  - Developing the microprogram controller `mpc.sv`.
  - Reviewing `rtl/docs/mmu_memory_spec.md` and syncing shared interface/package assumptions.
  - Adding/finalizing MMU width parameters such as `ELEM_W` and `ACC_W` in `npe_pkg.sv`.
  - Finishing `handshake_if.sv`.
- akhatgar:
  - `bert_ref.py` / `bert_ref_fixed.py` FP32 + fixed-point BERT encoder reference.
  - Drafting `reports/progress_1.md` for Fri Jun 19.
- guneet.matharu:
  - Preparing additional verification infrastructure for Week 3 integration.
  - `test_mac.py` still needs to be developed after the latest MAC branch/interface assumptions are clarified.
- j782yang:
  - Reconciling provisional MMU interfaces with:
    - `npe_pkg.sv`
    - `handshake_if.sv`
    - `interfaces.md`
  - Confirming:
    - fixed-point fractional-bit format
    - instruction word order
  - Waiting for shared MMU parameter/interface names to be finalized against Nola's documented assumptions in `rtl/docs/mmu_memory_spec.md`.
- sean.hua:
  - Reviewing integration assumptions against:
    - `npe_pkg.sv`
    - `interfaces.md`
    - future `vcu.sv` integration
  - Updating NVU modules to use package-based defaults where possible.

Stuck:
- j782yang:
  - `mac.sv` / `pe.sv` currently do not compile against the repo `npe_pkg.sv` because shared MMU width parameters such as `ELEM_W` and `ACC_W` are not yet added/finalized.


## Week 1
Done: 
- zsaghir:
  - Set up project infrastructure on branch `infra/zsaghir/skeleton` and opened an MR.
  - Added NVU core/top-level file stubs, interface documentation, and microprogram specification files on branch `rtl-nvu/zsaghir/init` and opened an MR.
  - Uploaded shared `architecture_overview.md` and committed the system architecture description.
- akhatgar:
  - Published the ISA specification.
- guneet.matharu:
  - Installed and verified the simulation toolchain on WSL/Ubuntu, including Verilator and cocotb.
  - Implemented `golden_compare.py` for RTL-vs-golden comparison with absolute tolerance support and a self-test.
  - Implemented `test_vcu_alu.py` cocotb unit test covering ADD, SUB, MIN, MAX, EQ, and GT across 8 lanes.
  - Implemented `test_vcu_reduce.py` cocotb unit test covering SUM and MAX reductions.
  - Implemented `testing/unit/Makefile` for cocotb + Verilator unit-test runs.
  - Fixed RTL paths from absolute to relative for cross-machine portability.
  - Pushed verification files to branch `testing/guneet/init`.
  - Confirmed `golden_compare.py` self-test passes.
- j782yang:
  - Added MMU and memory/control RTL stubs under `rtl/mmu/` and `rtl/mem/` on branch `rtl-mmu/j782yang/init`.
  - Set up local RTL simulation toolchain with Python venv, pytest, cocotb, and Verilator.
  - Drafted `rtl/docs/mmu_memory_spec.md`, covering MMU pipeline, PE/MAC structure, MRU/MWU, MIB/MMEM/NMEM, arbiter, data permutation, ICU, and external memory model.
  - Added the MMU + memory fabric paragraph to `architecture_overview.md`.
- sean.hua:
  - Added NVU sub-block stub files, e2e test stub, and progress log stub.
  - Pushed stub files `vcu_alu.sv`, `vcu_mult.sv`, `vcu_shift.sv`, `vcu_reduce.sv`, `vcu_permute.sv`, `scu.sv`, `srf.sv`, `lsu.sv`, `test_encoder.py`, and `progress_log.md`to branch `rtl-nvu/sean/init` and opened an MR.
  - Created GitLab issues for VCU operation blocks:
    - `rtl/nvu/vcu_alu.sv`
    - `rtl/nvu/vcu_mult.sv`
    - `rtl/nvu/vcu_shift.sv`
    - `rtl/nvu/vcu_reduce.sv`
    - `rtl/nvu/vcu_permute.sv`

Still going: 
- zsaghir:
    - Complete npe_pkg.sv by mirroring isa_spec
- akhatgar
    - bert_ref.py (FP)

Stuck: 
- N/A

Heads up: pwl.py and interfaces.md are what everything waits on — lock them next week.
