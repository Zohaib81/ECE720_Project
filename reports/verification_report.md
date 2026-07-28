# Verification, Coverage & Accuracy Report

**Owner:** guneet.matharu (Verification) · **Week 8** · measured on `testing/guneet/week8` after merging `origin/master` @ `0e3b68a`

Reproduce with `bash testing/scripts/run_all.sh` from the repository root.

---

## 1. Summary

| Tier | Result |
|---|---|
| Unit | **14 / 14 pass** |
| Integration — MMU | **PASS** — bit-exact across all four flag paths |
| Integration — NVU | **PASS** — all six functions bit-exact |
| End-to-end | **Not wired** (owner: zsaghir) |

All comparisons are **bit-exact (`atol = 0`)** against the software golden models in `sw/sim/`. Where a result is described as "bit-exact" below, it means *the RTL reproduces the golden model exactly*. It does **not** assert that the golden model is itself numerically correct — see §5.

---

## 2. Unit tier — 14 targets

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

## 3. Integration tier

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

## 4. Defect ledger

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
| 12 | rsqrt table under-resolved in its upper range | `rsqrt.hex` | akhatgar | **Open** — §5 |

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

## 5. Known gaps and limitations

Stated explicitly rather than left implicit.

1. **No golden-vs-truth check.** Every test compares RTL against the software golden. Nothing verifies the golden against float mathematics. This is how gap #12 below went unnoticed. Planned for Week 9.

2. **rsqrt table accuracy (open).** Measured against `1/√x`, the table carries **~29% relative error over x = 25–50** and **~41% over x = 50–100**: `slope[29]` quantizes to 0, so the segment is flat at 36 while true rsqrt falls from 36.2 to 25.6. Both the RTL and the golden reproduce this consistently, so every current test passes on it. LAYERNORM passed at the operand ranges exercised here; whether the encoder's actual variance reaches that range is **unanswered** (query outstanding with akhatgar).

3. **End-to-end unrun.** `npe_top` was an empty stub until `dec1243` (Jul 26) and is now fully wired, so this is **no longer blocked on the DUT**. `run_e2e.sh` remains a placeholder that exits non-zero rather than report coverage it does not have. All other e2e inputs are staged — `tb_npe.sv`, `test_encoder.py`, Makefile, and the five compiled artifacts. Wiring and running it is the Week 9 headline item.

4. **Design limitations recorded as passing tests** (flagged to zsaghir, possibly intentional):
   - **VSHIFT is SRA-only through the VCU** — `vcu.sv` hardwires `u_shift.op` to `1'b1`; `vcu_shift`'s SLL path has no route.
   - **VPERMUTE `op` and `amt` alias** — both are taken from the same immediate (`op = imm[1:0]`, `amt = imm[2:0]`), so with LANES=8, ROTL is reachable only at amt ∈ {0,4} and ROTR at {1,5}. Six of eight rotate distances are unreachable.
   - *Dead logic, not a defect:* saturating add/sub are implemented in `vcu.sv` as wide registered sums saturated on output, so `vcu_alu`'s add/sub results are discarded and its `OP_ADDS` (3'd6) is unreachable.

5. **Coverage is directed, not formal.** No functional-coverage instrumentation or constrained-random regression; confidence rests on golden-model equivalence over directed and randomised vectors.

6. **Simulation sizing.** Functional verification runs at `NUM_PE_SIM = 16`, not the paper's 128. Results are functional, not performance.

---

## 6. Accuracy statement

At the time of measurement:

- The **MMU** reproduces `mmu_model.matmul()` exactly across plain, bias, transpose+scale and accumulate-tiled operation.
- The **NVU** reproduces `nvu_model.py` exactly for COPY, GELU, VADD, SOFTMAX, LAYERNORM and LAYERNORM+residual.
- The **PWL unit** reproduces `pwl_fixed.eval_fixed()` exactly across all three tables and all segments, including clamps.

**No claim is made about full-encoder accuracy, the accuracy target, or cycle count** — the end-to-end flow has not been executed. Those remain Week 9 deliverables.
