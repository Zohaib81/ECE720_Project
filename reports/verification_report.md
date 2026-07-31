# Verification, Coverage & Accuracy Report

**Owner:** guneet.matharu (Verification) · **Week 9** · measured on `testing/guneet/week9` after merging `origin/master`, including `6d10d74` (rsqrt table regeneration) and `c4660b7` (encoder harness)

**All four tiers pass.** Reproduce with `bash testing/scripts/run_all.sh` from the repository root — roughly 4 minutes, dominated by the end-to-end encoder run.

---

## 1. Summary

| Tier | Result |
|---|---|
| Software model | **73 / 73 pass** — golden and shipped tables vs mathematics |
| Unit | **14 / 14 pass** |
| Integration — MMU | **PASS** — bit-exact across all four flag paths |
| Integration — NVU | **PASS** — all six functions bit-exact |
| End-to-end | **PASS** — full seq-16 encoder bit-exact vs golden, 1,463,261 cycles |

RTL comparisons are **bit-exact (`atol = 0`)** against the software golden models in `sw/sim/`. Where a result below is described as "bit-exact", it means *the RTL reproduces the golden model exactly*.

Because the RTL and the golden read the **same** `.hex` approximation tables, no RTL-tier test can detect a table-quality defect — both sides agree bit-exactly on a wrong value. The **software tier** exists to close that: it checks the golden model and the shipped tables against float mathematics, and it runs **first**, since the tiers below only carry meaning if it holds. This is what allows an accuracy statement here to mean more than "the RTL matches the golden."

---

## 2. Software tier — 73 checks

`bash testing/scripts/run_sw.sh`. Runs in seconds, needs no simulator.

| Suite | Owner | Coverage |
|---|---|---|
| `sw/sim/tests/` (67) | akhatgar | Golden models, compiler, fixed-point, performance model, and `test_rsqrt_precision.py` — the rsqrt operating-band spec (≤2.5% over x = 0.3…10), slope health, and a **workload-margin regression** asserting the encoder's real variance range stays ≥2× inside both table ends. Also a **parameter-drift guard** (`e008aae`) that parses `npe_pkg.sv` and fails if the performance model's geometry diverges from the RTL's |
| `testing/sw/test_table_artifacts.py` (6) | guneet.matharu | The three **shipped** `.hex` files the RTL loads, vs float mathematics |

The artifact check covers what neither existing suite did. `test_pwl_fixed.py` regenerates knots with `gen_knots()` and validates those — the generator, not the artifact — so a shipped table that drifted from the generator would pass. `test_rsqrt_precision.py` does load the shipped file, but only for rsqrt.

Two guards per table:

- **Per-code error vs float math** — within 2 LSB *or* 10% relative. Error is measured per Q8.8 **input code** against the correctly-rounded truth at that code, which isolates table error from input quantization; a continuous sweep blends the two and makes a steep function look broken when the real limit is Q8.8's input resolution. Deliberately a floor, not a precision spec: rsqrt's in-band tightness stays with `test_rsqrt_precision.py`, where the workload knowledge lives.
- **Flat-segment self-consistency** — `slope == 0` is a fault only where the table's own `kv` endpoints disagree. These functions are genuinely flat at their domain ends (gelu x = [−8, −4], exp x = [−11, −5.5]) and every table's final segment is its upper clamp, so zero slope alone proves nothing. A flat segment that cannot reach its own endpoint is broken regardless of the reference function. Validated against the pre-fix `rsqrt.hex` (`5178e5e`), where it flags segment 29 — slope 0 while `kv` moves −10 LSB across x = [50, 100] — the original defect, caught from the table file alone.

Measured margins on the current tables:

| Table | Segments | Domain | Max abs | Max rel |
|---|---|---|---|---|
| `gelu` | 24 | [−8, 8] | 2.0 LSB | — |
| `exp` | 16 | [−11, 0] | 1.0 LSB | — |
| `rsqrt` | 17 | [0.125, 32] | 10 LSB | **1.83%** in-band (0.3…10); 9.4% in guard bands |

---

## 3. Unit tier — 14 targets

Run individually with `make TEST=<name>` from `testing/unit/`.

### MMU compute blocks
| Target | Coverage |
|---|---|
| `adder_tree` | Balanced reduction vs golden, 64 randomised trials (N=16, IW=32) |
| `mac` | Product and accumulator over 200 cycles (W=16, ACC_W=48) |
| `pe` | Accumulator across 64 chunks (K=16) |

### NVU compute sub-blocks
| Target | Coverage |
|---|---|
| `alu` | All 6 ops across 8 lanes |
| `mult` | Full-precision 2W products (no requantize — see `requant`) |
| `shift` | SHL and ASHR, every shift amount |
| `reduce` | SUM and MAX |
| `permute` | ROTL / ROTR / REV, exhaustive over all 8 amounts |
| `scu` | SADD, SMUL at shamt 0/8/23, multi-cycle SDIV |

### NVU storage
| Target | Coverage |
|---|---|
| `vrf` | 32×512b multi-port file: 8 combinational reads, 4 writes, `wen3 > wen0` priority |
| `srf` | 16 registers, dual combinational read + synchronous write |

### Approximation and the combining stage
| Target | Coverage |
|---|---|
| `pwl` | All three tables (gelu, exp, rsqrt), **~1,440 points**, sweep range derived per-table from that table's own knots so every segment **including the zero-slope clamp segment** is selected |
| `requant` | VMUL requantize rounding on **both** paths: `src1_is_scalar=1` (VSMUL `>>15`, softmax) and `=0` (VVMUL `>>8`, layernorm). Every directed vector is asserted to discriminate round-half-up from truncation, so a truncating implementation cannot pass by accident |
| `vcu` | 9 sub-tests over the `vcu.sv` result-selection stage: ALU routing, **VADD overflow saturation**, VCMP (computed in `vcu.sv`, not `vcu_alu`), VSHIFT, reductions to the SRF port, permute, lane-mask write-back, `dst_is_scalar` routing, scalar-broadcast saturation |

---

## 4. Integration tier

### MMU (`test_mmu_matmul.py` → `tb_mmu.sv`)
Drives the real MIB / MMEM fabric. Bit-exact vs `mmu_model.matmul()` on all four flag paths:

- plain matmul
- bias
- transpose + scale (the QKᵀ/√d_k shape)
- `ACC_EN` K-tiling

### NVU (`test_nvu_funcs.py` → `tb_nvu.sv`)
Executes **real microprograms** through MPC / VRF / VCU / SCU / LSU. Bit-exact vs `nvu_model.py` on every function:

| Function | Path exercised |
|---|---|
| COPY | MMEM → MIB, lossless |
| GELU | PWL pass, MMEM → NMEM |
| VADD | saturating, MMEM + NMEM → NMEM |
| SOFTMAX | 3-pass microprogram + SDIV, MMEM → MIB |
| LAYERNORM | SDIV prologue + rsqrt PWL |
| LAYERNORM + residual | fused residual add |

Harness beat widths are read from the DUT (`len(dut.mmem_poke_data)`), not hardcoded, so the tests follow `npe_pkg` sim sizing automatically. Measured this run: `NUM_PE=16, LANES=32`.

---

## 5. End-to-end — full BERT encoder

`bash testing/scripts/run_e2e.sh` · ~3 min wall-clock.

The compiled seq-16 encoder program runs on `npe_top` (ICU + MMU + NVU + memory fabric) from `ext_mem.hex` until `HALT`, and both output regions are compared element-by-element against `golden.npz`.

| Measure | Result |
|---|---|
| Instructions retired | 233 |
| Cycles to HALT | **1,463,261** |
| `X1` (16 × 768) | **bit-exact vs golden** |
| `X3` (16 × 768) | **bit-exact vs golden** |
| vs analytical perf model | 1,463,261 measured / 1,847,040 predicted — **ratio 0.79** |

**Independently reproduced.** zsaghir first obtained this result on cocotb 2.0.1 / Verilator 5.050 / Python 3.12; it was re-run here on cocotb 1.9.2 / Verilator 5.032 / Python 3.14 and produced an **identical cycle count and instruction count**. The two runs also straddle the `golden.npz` regeneration (`2e9d1b6`): the original predates it, this one does not. That the result is unchanged confirms the refined rsqrt table did not perturb encoder output.

The RTL completes in **21% fewer cycles than the analytical model predicts**, which is a discrepancy in the model's favour and is left for discussion in the final report rather than treated as a defect here.

**Portability fix required.** The e2e Makefile used `$(abspath ../..)`, which expands to a path containing a space on a Windows-hosted clone (`.../ECE720 Project/team-15`); Make splits unquoted paths on whitespace, so every source reached Verilator as two broken tokens. Changed to relative paths and an out-of-tree `SIM_BUILD`, matching the unit and integration tiers. This was invisible on a space-free path — a reproducibility defect, not a logic one.

---

## 6. Defect ledger

Defects found by this tier, each reported with a minimal repro and fixed by its owner.

| # | Defect | Where | Owner | Status |
|---|---|---|---|---|
| 1 | Committed merge-conflict markers blocking tree-wide parsing | `npe_pkg.sv` | zsaghir | Fixed |
| 2 | Parse errors (stray `;`, missing `;`, unclosed paren) | `handshake_if.sv`, `pwl_unit.sv` | zsaghir | Fixed |
| 3 | Register file declared 5-deep instead of 32 | `vrf.sv` | zsaghir | Fixed |
| 4 | **SMUL signedness fault** — unsigned concatenation made `>>>` logical; negative products saturated to 2⁶³−1. Lints clean; simulation-only | `scu.sv` | sean.hua | Fixed |
| 5 | `PWL_MAX_SEGMENTS` 16 → 32; the 30-segment rsqrt table was truncated | `npe_pkg.sv` | zsaghir | Fixed |
| 6 | GELU deadlock — MPC stuck in `ST_WAIT` at uPC=1, `bundle_done` never pulsed | `mpc.sv` | zsaghir | Fixed |
| 7 | **PWL segment selection capped at `nseg−1`** — the zero-slope clamp segment was never selected, so out-of-domain inputs extrapolated instead of clamping | `pwl_unit.sv` | zsaghir | Fixed |
| 8 | Same off-by-one independently present in the **golden model** (`eval_fixed` clipped to `nseg−1`) | `pwl_fixed.py` | akhatgar | Fixed |
| 9 | NVU GELU write-back permutation — output was a permutation of the expected tile (4/128 in place) | `nvu_top.sv` | zsaghir | Fixed |
| 10 | **VMUL requantize truncated** where the golden rounds half-up | `vcu.sv` | zsaghir | Fixed |
| 11 | **VADD wrapped** where the golden saturates; `vcu_alu` had a correct saturating adder at `OP_ADDS` that the opcode map never selected | `vcu.sv` | zsaghir | Fixed |
| 12 | **rsqrt table under-resolved** — absolute-error segmentation on a function spanning magnitudes let the tail meet its 0.02 bound trivially, producing two huge segments whose Q8.8 slopes quantized to −1 and 0. Up to **41% relative error past x = 50**, invisible to every RTL test since both sides read the same ROM | `rsqrt.hex` | akhatgar | Fixed (`6d10d74`) |

### Defects in the verification tier itself
Recorded because they are the same class of risk and were self-reported:

| Defect | Consequence |
|---|---|
| `run_integration.sh` checked only `make`'s exit code — cocotb returns 0 even when a test fails its assertions | Reported "INTEGRATION PASSED" while NVU GELU was broken |
| `run_e2e.sh` was a stub returning exit 0 | Reported a passing e2e tier that executed nothing |
| PWL sweep hardcoded to ±4.0 | Skipped the clamp segments of gelu and rsqrt; defect #7 was visible on only one of three tables |
| NVU poke widths hardcoded to 8 | Correct only by accident (each beat's undriven tail overwritten by the next); would have broken silently when `NUM_PE` moved 8 → 16 |

Combined, the first two would have produced a **false accuracy sign-off**. Both failed in the direction of reporting success, which is why the regression rail now checks `results.xml` for `<failure>` on every tier.

**Recurring pattern worth noting for the final report:** defects #7, #10 and #11 share a shape — correct logic present in the design but the wrong path selected. In each case the per-unit test passed because it exercised the component directly, and only a test of the *combining* stage exposed the fault.

---

## 7. Known gaps and limitations

Stated explicitly rather than left implicit.

1. ~~**No golden-vs-truth check.**~~ **Closed (Week 9).** The software tier (§2) now validates the golden model and all three shipped tables against float mathematics, and runs first in the regression rail.

2. ~~**rsqrt table accuracy.**~~ **Closed (Week 9).** Resolved in two parts. akhatgar instrumented the encoder's layernorm path and measured the actual variance+eps range feeding rsqrt at **0.38 – 9.1** real units (LN1 ≈ 0.4, LN2 ≈ 6.4–9.1; consistent across seq 16/32 and multiple seeds) — so the 41% tail error was **latent, not live**: LAYERNORM and `golden.npz` were never materially wrong, though the margin to the coarse zone was only ~35%. The table was then regenerated with **relative-error** segmentation on the measured workload domain [0.125, 32] (≈3× guard band each side, clamped outside): 17 segments, no degenerate slopes, **1.83% worst-case relative error** across the operating band and ≤9.5% in the guard bands. `gelu.hex` and `exp.hex` are byte-identical; `golden.npz` was regenerated (LN outputs shift a few LSB).

   Independently re-measured for this report rather than taken from the fix report.

   **The methodological point is worth more than the fix:** the defect was invisible to every RTL test by construction, and the root cause was the *metric*, not the format — absolute-error fitting on a function spanning magnitudes. A second lesson pairs with it: the golden's input range is a **workload property**, so it must be measured, not assumed.

3. ~~**End-to-end unrun.**~~ **Closed (Week 9).** The full seq-16 encoder runs on `npe_top` and is bit-exact against the golden — see §5. `run_e2e.sh` is wired and the tier is in `run_all.sh`.

4. **No top-level coverage below full-encoder scale.** A `chain` target (a single `MATMUL → SOFTMAX` through `npe_top`) was declared in the integration Makefile but its test was never written, so it never ran; it has been removed rather than left as dead configuration. The full encoder subsumes it functionally, but is all-or-nothing: there is no intermediate rung between per-unit integration and a 1.5-million-cycle encoder run, which costs debuggability if the encoder regresses.

5. **Design limitations recorded as passing tests** (flagged to zsaghir, possibly intentional):
   - **VSHIFT is SRA-only through the VCU** — `vcu.sv` hardwires `u_shift.op` to `1'b1`; `vcu_shift`'s SLL path has no route.
   - **VPERMUTE `op` and `amt` alias** — both are taken from the same immediate (`op = imm[1:0]`, `amt = imm[2:0]`), so with LANES=8, ROTL is reachable only at amt ∈ {0,4} and ROTR at {1,5}. Six of eight rotate distances are unreachable.
   - *Dead logic, not a defect:* saturating add/sub are implemented in `vcu.sv` as wide registered sums saturated on output, so `vcu_alu`'s add/sub results are discarded and its `OP_ADDS` (3'd6) is unreachable.

6. **End-to-end verified at seq-16 only.** The project plan's contingency (§6, Risks) names *"a single encoder at sequence length 64/128"* as the primary deliverable if bring-up ran late. The measured result is **seq-16** — below that target. The compiler generates other lengths (`encoder_program.py --seq N`), and the run cost scales with the sequence, so a longer run is a matter of time rather than capability. Sequence lengths other than 16 are unverified.

7. **Cycle count recorded, not reconciled.** Measured 1,463,261 vs the analytical model's 1,847,040 — the RTL is 21% faster than predicted. The milestone asks for the count to be *recorded against* the model, which it is, but the discrepancy is unexplained and needs a written explanation in the final report.

8. **Coverage is directed, not formal.** No functional-coverage instrumentation or constrained-random regression; confidence rests on golden-model equivalence over directed and randomised vectors.

9. **Simulation sizing.** Functional verification runs at `NUM_PE_SIM = 16`, not the paper's 128. Results are functional, not performance.

---

## 8. Accuracy statement

At the time of measurement:

- The **approximation tables** track their float reference within 2 LSB (gelu, exp) and 1.83% relative across the layernorm operating band (rsqrt), with no degenerate segments.
- The **MMU** reproduces `mmu_model.matmul()` exactly across plain, bias, transpose+scale and accumulate-tiled operation.
- The **NVU** reproduces `nvu_model.py` exactly for COPY, GELU, VADD, SOFTMAX, LAYERNORM and LAYERNORM+residual.
- The **PWL unit** reproduces `pwl_fixed.eval_fixed()` exactly across all three tables and all segments, including clamps.

- The **full encoder** reproduces `golden.npz` exactly on both output regions for seq-16, in 1,463,261 cycles.

Together these chain: the tables are correct against mathematics, the golden is correct against the tables, the RTL is bit-exact against the golden at block level, and the assembled accelerator is bit-exact against the golden end-to-end. The accuracy claim is therefore anchored to mathematics rather than being merely self-consistent.

**Scope of the claim.** Verified at seq-16 on a single encoder layer's program, at `NUM_PE_SIM = 16` rather than the paper's 128. Other sequence lengths, the full 12-layer stack, and paper-scale sizing are unverified. The 0.79 measured-to-predicted cycle ratio is reported, not explained — reconciling the performance model is outstanding.
