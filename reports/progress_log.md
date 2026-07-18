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

## Week 7
Done:
- j782yang:
  - Supported MMU and memory-fabric bring-up using the generated encoder artifacts:
    - `program.hex`
    - `ext_mem.hex`
    - `manifest.json`
    - `golden.npz`
  - Ran the MMU/memory path against the generated seq-16 encoder workload.
  - Documented and reviewed historical end-to-end risks on the MMU side:
    - address-map overflows
    - `TRANSPOSE_B` stride/addressing issues
  - Added protection against address-map reuse issues through MIB phase-reuse assertions.
  - Rewrote Section 3 of `architecture_overview.md` from planned architecture to as-built implementation.
  - Documented:
    - `mmu_pipeline.sv`
    - `mmu_top.sv`
    - `mru.sv`
    - `mib.sv`
    - `mmem.sv`
    - `nmem.sv`
    - `data_permute.sv`
    - `arbiter.sv`
    - `mwu.sv`
    - `icu.sv`
    - `ext_mem_model.sv`
  - Updated documentation to reflect the final memory-fabric datapath:
    - `mru -> mib -> mmu -> mmem -> nvu -> nmem`
    - `-> data_permute -> arbiter -> mwu -> external memory`
- sean.hua:
  - Completed the encoder end-to-end validation test:
    - `testing/e2e/test_encoder.py`
  - Added:
    - HALT detection
    - cycle counting
    - external-memory debug reads
    - bit-exact X1/X3 comparison against `golden.npz`
    - performance-model reporting
  - Performed the first full end-to-end elaboration attempt.
  - Confirmed the end-to-end test infrastructure is ready for encoder execution.
  - Localized the remaining blocker to:
    - `rtl/top/npe_top.sv`


Still going:

Blocked:
- sean.hua:
  - End-to-end encoder execution is blocked because:
    - `rtl/top/npe_top.sv` is currently an unimplemented stub.
    - `tb_npe.sv` cannot elaborate until `module npe_top` is implemented.
  - All compiler artifacts, validation infrastructure, and encoder testbenches are staged and verified.

Heads up:
- j782yang:
  - Full end-to-end elaboration on the MMU/memory side remained dependent on finalized shared address-width parameters:
    - `EXT_AW`
    - `MMEM_AW`
    - `NMEM_AW`
- sean.hua:
  - First end-to-end elaboration attempt
  - The remaining blocker before the full encoder run is completion of `rtl/top/npe_top.sv`.


## Week 6
Done:
- j782yang:
  - Implemented the Instruction Control Unit:
    - `rtl/mem/icu.sv`
  - Added instruction fetch and decode support for the ISA 8-word instruction format:
    - opcode / flags
    - dst
    - s0
    - s1
    - M
    - N
    - K
    - imm
  - Dispatches instructions to the appropriate execution engine:
    - `LOAD` -> MRU
    - `STORE` -> MWU
    - `MATMUL` -> MMU
    - NVU operations -> NVU
  - Implemented strictly in-order execution:
    - waits for each engine's `done` pulse before fetching the next instruction
  - Added halt handling:
    - latches `halted` on `OP_HALT`
    - counts retired instructions
- zsaghir:
  - Implemented the complete NVU top-level integration module:
    - `rtl/nvu/nvu_top.sv`
  - Integrated:
    - MPC
    - LSU
    - VRF
    - VCU
    - SRF
    - SCU
    - PWL unit
  - Updated `mpc.sv`:
    - tensor iteration support
    - row/chunk tracking
    - multi-pass execution for Softmax and LayerNorm
    - partial-vector handling
    - bundle-completion synchronization
  - Updated `vrf.sv`:
    - implemented a full 32-entry vector register file
    - corrected storage organization and addressing
    - expanded to 8 read ports and 4 write ports
  - Updated `vcu.sv`:
    - improved scalar operand handling
    - improved lane masking support
    - improved nonlinear-operation support
    - added registered completion behavior
  - Updated `pwl_unit.sv`:
    - fixed piecewise-linear segment selection
    - fixed coefficient handling
- akhatgar:
  - Completed and merged the full compiler flow to `master`:
    - `assembler.py`
    - `encoder_program.py`
  - Added instruction assembly and disassembly support:
    - instruction <-> `program.hex`
  - Implemented full encoder program generation:
    - 234 instructions for sequence length 16
  - Added generation of:
    - `program.hex`
    - external-memory image
    - `golden.npz`
    - `manifest.json`
  - Committed sequence-length-16 build artifacts under:
    - `sw/compiler/build/`
  - Added compiler verification suite:
    - `sw/sim/tests/test_compiler.py`
  - Added checks for:
    - ISA round-trip correctness
    - encoder operation mix
    - manifest/golden consistency
    - microprogram dispatch layout
    - HALT behavior
    - build determinism
  - Rewrote `sw/README.md`:
    - repository layout
    - build instructions
    - reproducibility steps
  - Software test suite status:
    - 59 / 59 tests passing
- sean.hua:
  - Added the top-level e2e cocotb wrapper:
    - `testing/integration/tb_npe.sv`
  - Added the e2e Makefile:
    - `testing/e2e/Makefile`
  - `tb_npe.sv` wraps the planned `npe_top.sv` interface and exposes:
    - `clk`
    - `rst_n`
    - `start`
    - `halted`
    - `instr_count`
    - external memory debug read ports
    - MMEM debug read ports
    - NMEM debug read ports
  - Passed generated file parameters through the wrapper for:
    - `program.hex`
    - `ext_mem.hex`
    - `nvu_prog.hex`
    - GELU / EXP / RSQRT PWL tables
  - Coordinated top-level integration assumptions for `npe_top.sv`, including expected debug ports and memory address-width parameters.
  - Staged the e2e infrastructure ahead of the finalized `npe_top.sv` implementation.
  - Fixed an `SMUL` signedness bug in `rtl/nvu/scu.sv`.
  - Updated the SCU `SMUL` rounding path so the round-half-up offset is explicitly signed before being added to the signed product.
  - Fixed the case where a negative `SMUL` product could be interpreted as a huge unsigned value and incorrectly saturate to max positive.
- guneet.matharu:
  - Stood up the integration-verification tier under `testing/integration/`.
  - Built acceptance tests for both the MMU and NVU paths using the real memory fabric:
    - MIB
    - MMEM
    - NMEM
  - Added MMU integration testing:
    - `tb_mmu.sv`
    - MMU integration test
  - Verified MMU functionality bit-exact against `mmu_model.py` across:
    - plain MATMUL
    - bias-enabled MATMUL
    - transpose + scale (`QK^T / sqrt(d_k)`)
    - `ACC_EN` K-tiling
  - Added NVU integration infrastructure:
    - `tb_nvu.sv`
    - `test_nvu_funcs.py`
  - Added integration testing for:
    - COPY
    - GELU
    - VADD
    - SOFTMAX
    - LAYERNORM
  - Verified COPY is bit-exact against `nvu_model.py`.
  - Localized a GELU deadlock to:
    - `mpc.sv`
    - state `ST_WAIT`
    - microprogram counter `uPC = 1`
  - Determined the root cause as:
    - nonlinear bundle dispatched
    - `bundle_done` never asserted
    - PWL operation never retired
  - Reported the issue to the owner with an exact reproduction case.
  - Updated the integration build flow:
    - fixed relative-path issues
    - redirected `SIM_BUILD` into `$HOME`
    - added reduced-size simulation support (`NUM_PE_SIM`)
    - added `handshake_if.sv` package dependencies
    - suppressed non-blocking width warnings in `pwl_unit.sv` and `mpc.sv`
  - Added:
    - `testing/scripts/run_integration.sh`
  - Diagnosed and worked around a `--trace-structs` simulation hang caused by dumping large memory arrays.
  - Updated the flow so tracing is disabled by default and enabled explicitly when needed.
  - Verified Sean's SCU SMUL signedness fix:
    - reran the original failing case
      - `a = -2678`
      - `b = 2881`
      - `shamt = 8`
    - test now passes
  - Unit-test status:
    - 10 / 12 tests passing

Still going:
- akhatgar:
  - Supporting top-level bring-up with golden-vector and address-map assistance.
  - Beginning PR2 report preparation.

Blocked:
- guneet.matharu:
  - NVU GELU and VADD integration are blocked by:
    - PWL-retire deadlock in `nvu_top.sv` / `mpc.sv`
    - `uPC = 1`
    - owner: `zsaghir`
  - `pwl_unit` testing is blocked because:
    - `PWL_MAX_SEGMENTS` is still 16
    - frozen coefficient tables require 32 segments
    - owner: `zsaghir`
  - `vrf` unit test requires updates because:
    - `vrf.sv` was rewritten to an 8R / 4W multi-port interface
    - existing test targets the old 1R / 1W interface

## Week 5
Done:
- j782yang:
  - Finished the MMU memory subsystem (NMEM side):
    - rtl/mem/nmem.sv  — banked single-port NMEM, low-order interleaved; full-vector LSU read/write + MWU bus read port.
    - rtl/mem/data_permute.sv — data-permutation hook (v1 identity; interface point for strided / indexed permute).
    - rtl/mem/arbiter.sv — NVU/MWU arbitration into NMEM.
    - rtl/mem/mwu.sv — memory write unit, drains NMEM -> external memory at BUS_ELEMS elements/cycle.
  - Committed Week 5 mem work to rtl-mmu/j782yang/week5.
  - Merged Week 5 mem work to master.
- zsaghir:
  - Updated `npe_pkg.sv`:
    - added missing shared parameters
    - added `sat16()` saturation helper
    - corrected parameter values
  - Updated `vcu.sv`:
    - VMUL path now performs shift-before-saturate
    - supports LayerNorm and Softmax requantization requirements
  - Updated `vrf.sv`:
    - fixed register-file width issues
    - fixed register-file depth issues
  - Updated `pwl_unit.sv`:
    - corrected parameter values
    - corrected parameter definitions
  - Designed `rtl/nvu/mpc.sv`:
    - accepts opcode and flags from ICU using a ready/valid interface
    - reads microprogram memory
    - dispatches microinstructions to:
      - LSU
      - VCU
      - SCU
- sean.hua:
  - Created `testing/e2e/` scaffolding for the planned end-to-end RTL test flow.
  - Added `testing/e2e/README.md`.
  - Documented the expected end-to-end generated artifacts:
    - `program.hex`
    - `ext_mem.hex`
    - `nvu_prog.hex`
    - `golden.npz`
    - `manifest.json`
  - Documented the planned artifact-generation commands:
    - `python3 compiler/microasm.py`
    - `python3 compiler/encoder_program.py --seq 16`
  - Confirmed `microasm.py` exists under `sw/compiler/` and successfully generates `nvu_prog.hex`.
  - Confirmed `encoder_program.py` is not present yet in Week 5 and is expected during Week 6.
  - Confirmed `lsu.sv` remains unchanged this week; LSU integration will be checked once `mpc.sv` / `nvu_top.sv` are done.
- guneet.matharu:
  - Completed unit-test backfill for implemented RTL blocks.
  - Added five new cocotb unit tests:
    - `test_pwl_unit.py`
      - sweeps Q8.8 inputs through the PWL unit for GELU / EXP / RSQRT
      - checks bit-exact output against `sw/sim/pwl_fixed.eval_fixed` with `atol=0`
    - `test_vrf.py`
      - tests registered read behavior with 1-cycle latency
      - tests synchronous write behavior
      - verifies the read-before-write property needed by MPC sequencing
    - `test_srf.py`
      - tests dual combinational read ports and synchronous write
      - verifies behavior against a Python shadow model
    - `test_scu.py`
      - tests `SADD`
      - tests `SMUL` round-half-up and saturation with `shamt = 0, 8, 23`
      - tests the multi-cycle `SDIV` restoring divider
      - tests the divide-by-nonpositive guard
    - `test_vcu_permute.py`
      - tests `ROTL`, `ROTR`, and `REV`
      - exhaustively checks every rotate amount
  - Added `tb_pwl.sv`, a flat testbench wrapper for `pwl_unit`.
    - This re-exposes the `handshake_if` interface as plain top-level ports so cocotb/Verilator can drive and observe the PWL unit.
  - Extended `testing/unit/Makefile` with five new unit-test targets:
    - `pwl`
    - `vrf`
    - `srf`
    - `scu`
    - `permute`
  - Added staging of frozen `.hex` tables into the simulation run directory for `pwl_unit` `$readmemh`.
  - Fixed a latent Makefile regression:
    - VCU blocks now import `npe_pkg.sv`, but the old `alu`, `reduce`, `mult`, and `shift` targets did not list the package as a compile source.
    - Added `npe_pkg.sv` to all VCU unit-test targets.
  - Updated `testing/scripts/run_unit.sh` to run the full suite of 12 unit tests.
  - Ran the full unit-test suite against latest `master`:
    - 9 / 12 tests passing
  - Found a real RTL simulation bug in `scu.sv`:
    - `SMUL` signedness bug causes negative products to saturate to `2^63 - 1`
    - reported the issue to Sean
  - Reported additional RTL/package issues to owners:
    - missing `npe_pkg.sv` symbols
    - `PWL_MEM_DEPTH` / `PWL_MAX_SEGMENTS` truncating frozen tables
    - `NUM_PE` simulation sizing issue
    - `pwl_unit` table-decode bug
    - `vrf` register-file depth bug
    - `vcu.sv` `VMUL` requantize issue
- akhatgar:
  - Completed and merged `microasm.py` v1.1 to `master`.
  - Added LSU region tags:
    - `@s0`
    - `@s1`
    - `@dst`
    - `@prm`
    - `@prm2`
  - These tags tell the MPC which ISA operand region a transfer addresses.
  - Added the `?res` bundle prefix so layernorm fused-residual bundles can be skipped when `RESIDUAL_EN` is off.
  - Added requantize shifts on `VMUL` / `SMUL`:
    - softmax shift = 15
    - layernorm shifts = 8 / 23
  - Updated the fixed-point math so it stays in Q8.8 instead of saturating.
  - Updated all five microprograms to the new syntax:
    - `gelu.mprog`
    - `softmax.mprog`
    - `layernorm.mprog`
    - `vadd.mprog`
    - `copy.mprog`
  - Verified the microprograms assemble cleanly.
  - Confirmed dispatch layout is unchanged:
    - `GELU @ 0`
    - `SOFTMAX @ 16`
    - `LAYERNORM @ 32`
    - `VADD @ 64`
    - `COPY @ 80`
  - Confirmed full software suite is passing:
    - 54 / 54 tests green.
  - The microprogram bundle format is now frozen on `master` for Zobe’s `mpc.sv` implementation.

Still going:
- akhatgar:
  - Reconciling `nvu_model.py` softmax/layernorm integer semantics with the new requantize shifts so golden and RTL agree bit-for-bit.
  - `test_nvu_funcs` in Week 6 will be the arbiter for RTL/golden agreement.
  - Week 6 compiler work:
    - `assembler.py`
    - `encoder_program.py`
  - These are already written and verified against `master`.
  - Current seq-16 generation produces:
    - 234 instructions
    - `golden.npz`
    - `manifest.json`
  - These will be pushed with the build artifacts next week.

Stuck:
- guneet.matharu:
  - `pwl` and `vrf` tests fail to build because `npe_pkg.sv` is missing package constants:
    - `FRAC`
    - `DATA_W`
    - `VEC_W`
  - `pwl_unit.sv` table memories are declared as packed vectors but indexed as words.
  - `vrf.sv` has a `VR_WIDTH` typo and register-file depth issue.
  - `scu` test fails on the `SMUL` signedness bug in `scu.sv`.
  - Week 4 integration tests remain build-ahead:
    - GELU path integration test
    - MMU matmul integration test
  - These are still gated on missing `npe_pkg.sv` symbols and related RTL/package fixes.

## Week 4
Done:
- zsaghir:
  - Updated `rtl/docs/interfaces.md` to include the missing LSU boundaries:
    - `LSU -> NMEM`
    - `NMEM -> LSU`
  - Wrote a draft of `rtl/docs/microprog_spec.md`.
  - Implemented `rtl/nvu/vcu.sv`.
  - Continued NVU interface/control integration work.

- akhatgar:
  - Implemented the FP32 BERT-Base encoder reference:
    - `sw/sim/bert_ref.py`
  - Added synthetic weights by default so tests/CI do not require PyTorch.
  - Added optional HuggingFace `bert-base-uncased` path for local real-accuracy runs.
  - Implemented the bit-accurate fixed-point BERT encoder:
    - `sw/sim/bert_ref_fixed.py`
  - Built `bert_ref_fixed.py` on top of:
    - `fixed_point.py`
    - `pwl_fixed.py`
    - MMU golden model
    - NVU golden model
  - Added BERT reference accuracy tests:
    - `sw/sim/tests/test_bert_ref.py`
  - Confirmed fixed-point encoder tracks the FP32 reference at cosine similarity greater than `0.995`.
  - Software test suite reached 54 passing tests.
  - Merged Week 4 software work to `master` after syncing on top of latest `interfaces.md` changes with no conflicts.
- guneet.matharu:
  - Fixed the CI/unit-test script setup so the lint/unit-test script now runs properly.
  - Merged the CI script fix to `master`.
  - Built the integration test harness under `testing/integration/`:
    - Makefile targets for `gelu` and `mmu_matmul`
    - flat SystemVerilog wrapper `tb_pwl_unit.sv`
    - reusable valid/ready driver `testing/common/handshake.py`
  - Added GELU path integration test:
    - `test_gelu_path.py`
    - sweeps Q8.8 inputs through the PWL unit
    - checks bit-exact output against `sw/sim/pwl_fixed.py` with `atol=0`
  - Added MMU matmul integration test:
    - `test_mmu_matmul.py`
    - testbench impersonates MIB/MMEM memories
    - drives a MATMUL command
    - captures MMEM writes
    - compares against `sw/sim/mmu_model.py` with `atol=0`
    - sized down to `NUM_PE=8` for simulation
  - Fixed RTL parse/lint issues that were blocking tree-wide Verilator parsing:
    - resolved committed merge-conflict markers in `npe_pkg.sv`
    - restored `ELEM_W` / `ACC_W`
    - restored `SREG_W` / `NUM_SREGS`
    - fixed stray/missing semicolons
    - fixed unclosed-if parse errors in:
      - `handshake_if.sv`
      - `pwl_unit.sv`
      - `vrf.sv`
  - Reported remaining semantic lint errors to owners with exact file/line references:
    - `FRAC`
    - `sat16`
    - `DATA_W`
    - `VR_WIDTH`
    - missing MMU/memory `npe_pkg.sv` constants
- j782yang:
  - Built the MMU memory fabric:
    - `ext_mem_model.sv`
    - `mib.sv`
    - `mmem.sv`
    - `mru.sv`
  - Implemented the 5-stage MMU control FSM in `mmu_top.sv`.
  - Added MATMUL streaming support through the PE array with:
    - row addressing
    - column-block addressing
    - K-chunk addressing
    - bias flag support
    - transpose flag support
    - scale flag support
    - accumulation flag support
  - Committed Week 4 MMU work to `rtl-mmu/j782yang/week4`.
  - Merged Week 4 MMU work to `master`.
- sean.hua:
  - Implemented `rtl/nvu/lsu.sv`.
  - Aligned `lsu.sv` with the updated `interfaces.md` LSU boundaries:
    - `MMEM -> LSU`
    - `NMEM -> LSU`
    - `LSU -> MIB`
    - `LSU -> NMEM`
  - Implemented the LSU as a `VRWIDTH`-wide ready/valid router using `handshake_if.sv`.
  - Used a temporary local lint wrapper to lint `lsu.sv` with `handshake_if` interface ports.

Still going:
- zsaghir:
  - Individual component testing.
  - Continue debugging undefined shared parameters/signals reported by CI lint:
    - `FRAC`
    - `DATA_W`
    - `VR_WIDTH`
  - Continue NVU control/integration work.

- akhatgar:
  - Golden-vector dump:
    - emitting per-layer golden tensors from `bert_ref_fixed.py`
    - planned outputs include Q/K/V, scores, and X1/X2/X3 intermediates for integration/e2e tests.
  - Week 5 prep:
    - micro-assembler `microasm.py`
    - GELU microprogram
    - softmax microprogram
    - layernorm microprogram

- guneet.matharu:
  - Continue helping debug the CI lint-stage failures.
  - Continue RTL verification support as new Week 4 modules land.

- j782yang:
  - MMU currently does not lint clean because some shared package/interface definitions are still missing.
  - Waiting on package updates for:
    - `MIB_AW`
    - `MMEM_AW`
    - flag definitions such as `FLG_*`
  - Week 5 plan:
    - finish `nmem` banks
    - finish `data_permute`
    - finish `arbiter`
    - finish `mwu`

- sean.hua:
  - Continue LSU integration support once `vcu.sv` / `nvu_top.sv` connect the actual `handshake_if` instances.
  - Prepare for any LSU adjustments required by integration testing.

Stuck:
- guneet.matharu:
  - Week 4 integration tests remain build-ahead because they cannot run until shared package/memory constants are added to `npe_pkg.sv`:
    - `MIB_AW`
    - `MMEM_AW`
    - `EXT_AW`
    - `BUS_ELEMS`
    - `LANES`
    - `FRAC`
    - `DATA_W`
  - `FLG_*` versus `FLAG_*_EN` flag names still need to be reconciled.
  - First green run of each integration test will need one-time timing calibration against the waveform.

- CI:
  - CI lint stage is still failing due to undefined shared parameters/functions across MMU/NVU modules:
    - `FRAC`
    - `sat16`
    - `DATA_W`
    - `VR_WIDTH`
    - `MIB_AW`
    - `MMEM_AW`
    - `FLG_*`

- j782yang:
  - MMU memory/control modules cannot fully lint until missing package definitions are added to `npe_pkg.sv`.

Heads up:
- `bert_ref_fixed.py` is now the reference for end-to-end RTL checks.
- Once MMU/NVU integration is ready, integration tests should use the per-layer outputs from `bert_ref_fixed.py`.
- Golden output format is documented in:
  - `sw/docs/golden_format.md`
- BERT tests are NumPy-only for CI; HuggingFace/PyTorch path is local-only.

## Week 3
Done:
- akhatgar:
  - Implemented bit-exact fixed-point PWL evaluation in `sw/sim/pwl_fixed.py`.
  - Generated frozen coefficient tables using `sw/sim/gen_knot_tables.py`:
    - `sw/sim/tables/gelu.hex`
    - `sw/sim/tables/exp.hex`
    - `sw/sim/tables/rsqrt.hex`
  - Wrote per-operation golden models:
    - `sw/sim/mmu_model.py`
    - `sw/sim/nvu_model.py`
  - Completed the analytical performance/cycle model:
    - `sw/sim/perf_model.py`
  - Added the golden-vector file-format spec:
    - `sw/docs/golden_format.md`
  - Updated ISA to v1.1 with the `COPY` opcode for MMEM → MIB staging.
  - Fixed the PWL knot-table capacity off-by-one issue.
  - Software test suite reached 50 passing unit tests.

- j782yang:
  - Implemented the full five-stage MMU pipeline in `mmu_pipeline.sv`:
    - data selection
    - inner product
    - adder-tree reduction
    - accumulation
    - quantization to 16-bit MMEM outputs
  - Integrated the MMU pipeline behind a valid/ready command/MIB/MMEM boundary.
  - Confirmed the processing element is unit-verified bit-exact against the golden model.
  - Full-pipeline matmul integration test is planned for Week 4.

- zsaghir:
  - Implemented the PWL approximation unit `pwl_unit.sv`.
  - Added support for loading and storing all three coefficient tables:
    - GELU
    - EXP
    - RSQRT
  - Added function selection control for the active PWL table.
  - Implemented the PWL computation path using:
    - clamping
    - priority encoding
    - interpolation
    - saturation
  - Continued shared contract work around:
    - `npe_pkg.sv`
    - `interfaces.md`
    - `handshake_if.sv`

- sean.hua:
  - Implemented:
    - `vcu_permute.sv`
    - `scu.sv`
    - `srf.sv`
  - Updated all NVU compute modules to use centralized architectural defaults from `npe_pkg.sv`:
    - `vcu_alu.sv`
    - `vcu_mult.sv`
    - `vcu_shift.sv`
    - `vcu_reduce.sv`
    - `vcu_permute.sv`
    - `scu.sv`
    - `srf.sv`
  - Migrated modules away from local hardcoded parameter assumptions where possible.
  - Continued coordination through the shared progress log and weekly status tracking.

- guneet.matharu:
  - Added MMU primitive cocotb tests:
    - `test_mac.py`
    - `test_pe.py`
    - `test_adder_tree.py`
  - Updated tests to read sizes/widths from the DUT or shared package assumptions where possible.
  - Wired `run_unit.sh` as the unit-test entry point.
  - Confirmed seven RTL unit tests pass locally:
    - four NVU compute tests
    - three MMU primitive tests

Still going:
- akhatgar:
  - `bert_ref.py` / fixed-point BERT reference moved to Week 4.
  - Continuing golden-vector and encoder-reference support for integration.

- j782yang:
  - Full MMU pipeline / matmul integration test planned for Week 4.
  - Memory read path integration begins in Week 4.

- zsaghir:
  - PWL unit GELU error-bound verification moves to Week 4.
  - Register-file functionality testing moves to Week 4.
  - Microprogram specification and MPC work continue into Weeks 4–5.
  - NVU top-level integration is deferred until NVU internals and interfaces are stable.

- sean.hua:
  - Preparing for Week 4 NVU integration work.
  - `lsu.sv` implementation begins after `interfaces.md` / `handshake_if.sv` paths are finalized.

- guneet.matharu:
  - Verification of Week 3 NVU additions moves to Week 4:
    - `vcu_permute.sv`
    - `scu.sv`
    - `srf.sv`
  - Integration-tier tests begin in Week 4.

Stuck:
- CI:
  - GitLab pipeline is still in bring-up.
  - Lint-stage failure / runner timeout is targeted for Week 4 resolution.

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
