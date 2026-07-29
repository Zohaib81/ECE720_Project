# Verification, Coverage & Accuracy Report

**Owner:** guneet.matharu (Verification) · **Week 9** · measured on `testing/guneet/week9` after merging `origin/master` (incl. `6d10d74`, rsqrt table regeneration)

Reproduce with `bash testing/scripts/run_all.sh` from the repository root.

---

## 1. Summary

| Tier | Result |
|---|---|
| Software model | **72 / 72 pass** — golden and shipped tables vs mathematics |
| Unit | **14 / 14 pass** |
| Integration — MMU | **PASS** — bit-exact across all four flag paths |
| Integration — NVU | **PASS** — all six functions bit-exact |
| End-to-end | **Not run** — see §5.3 |

RTL comparisons are **bit-exact (`atol = 0`)** against the software golden models in `sw/sim/`. Where a result below is described as "bit-exact", it means *the RTL reproduces the golden model exactly*.

Because the RTL and the golden read the **same** `.hex` approximation tables, no RTL-tier test can detect a table-quality defect — both sides agree bit-exactly on a wrong value. The **software tier** exists to close that: it checks the golden model and the shipped tables against float mathematics, and it runs **first**, since the tiers below only carry meaning if it holds. This is what allows an accuracy statement here to mean more than "the RTL matches the golden."

---

## 2. Software tier — 72 checks

`bash testing/scripts/run_sw.sh`. Runs in seconds, needs no simulator.

| Suite | Owner | Coverage |
|---|---|---|
| `sw/sim/tests/` (66) | akhatgar | Golden models, compiler, fixed-point, performance model, and `test_rsqrt_precision.py` — the rsqrt operating-band spec (≤2.5% over x = 0.3…10), slope health, and a **workload-margin regression** asserting the encoder's real variance range stays ≥2× inside both table ends |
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

## 5. Defect ledger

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

## 6. Known gaps and limitations

Stated explicitly rather than left implicit.

1. ~~**No golden-vs-truth check.**~~ **Closed (Week 9).** The software tier (§2) now validates the golden model and all three shipped tables against float mathematics, and runs first in the regression rail.

2. ~~**rsqrt table accuracy.**~~ **Closed (Week 9).** Resolved in two parts. akhatgar instrumented the encoder's layernorm path and measured the actual variance+eps range feeding rsqrt at **0.38 – 9.1** real units (LN1 ≈ 0.4, LN2 ≈ 6.4–9.1; consistent across seq 16/32 and multiple seeds) — so the 41% tail error was **latent, not live**: LAYERNORM and `golden.npz` were never materially wrong, though the margin to the coarse zone was only ~35%. The table was then regenerated with **relative-error** segmentation on the measured workload domain [0.125, 32] (≈3× guard band each side, clamped outside): 17 segments, no degenerate slopes, **1.83% worst-case relative error** across the operating band and ≤9.5% in the guard bands. `gelu.hex` and `exp.hex` are byte-identical; `golden.npz` was regenerated (LN outputs shift a few LSB).

   Independently re-measured for this report rather than taken from the fix report.

   **The methodological point is worth more than the fix:** the defect was invisible to every RTL test by construction, and the root cause was the *metric*, not the format — absolute-error fitting on a function spanning magnitudes. A second lesson pairs with it: the golden's input range is a **workload property**, so it must be measured, not assumed.

3. **End-to-end unrun.** `npe_top` was an empty stub until `dec1243` (Jul 26) and is now fully wired, so this is **no longer blocked on the DUT**. `run_e2e.sh` remains a placeholder that exits non-zero rather than report coverage it does not have. Ownership is shared: bring-up is driven by sean.hua, `run_e2e.sh` is zsaghir's, and the accuracy sign-off against `golden.npz` is verification's. All other inputs are staged — `tb_npe.sv`, `test_encoder.py`, Makefile, and the five compiled artifacts.

4. **Design limitations recorded as passing tests** (flagged to zsaghir, possibly intentional):
   - **VSHIFT is SRA-only through the VCU** — `vcu.sv` hardwires `u_shift.op` to `1'b1`; `vcu_shift`'s SLL path has no route.
   - **VPERMUTE `op` and `amt` alias** — both are taken from the same immediate (`op = imm[1:0]`, `amt = imm[2:0]`), so with LANES=8, ROTL is reachable only at amt ∈ {0,4} and ROTR at {1,5}. Six of eight rotate distances are unreachable.
   - *Dead logic, not a defect:* saturating add/sub are implemented in `vcu.sv` as wide registered sums saturated on output, so `vcu_alu`'s add/sub results are discarded and its `OP_ADDS` (3'd6) is unreachable.

5. **Coverage is directed, not formal.** No functional-coverage instrumentation or constrained-random regression; confidence rests on golden-model equivalence over directed and randomised vectors.

6. **Simulation sizing.** Functional verification runs at `NUM_PE_SIM = 16`, not the paper's 128. Results are functional, not performance.

---

## 7. Accuracy statement

At the time of measurement:

- The **approximation tables** track their float reference within 2 LSB (gelu, exp) and 1.83% relative across the layernorm operating band (rsqrt), with no degenerate segments.
- The **MMU** reproduces `mmu_model.matmul()` exactly across plain, bias, transpose+scale and accumulate-tiled operation.
- The **NVU** reproduces `nvu_model.py` exactly for COPY, GELU, VADD, SOFTMAX, LAYERNORM and LAYERNORM+residual.
- The **PWL unit** reproduces `pwl_fixed.eval_fixed()` exactly across all three tables and all segments, including clamps.

Together these chain: the tables are correct against mathematics, the golden is correct against the tables, and the RTL is bit-exact against the golden. That is what makes the accuracy claim end-to-end at the block level rather than merely self-consistent.

**No claim is made about full-encoder accuracy, the accuracy target, or cycle count** — the end-to-end flow has not been executed.
