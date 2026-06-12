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
