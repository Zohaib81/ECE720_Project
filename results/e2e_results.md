# End-to-End Encoder Results

**Owner:** guneet.matharu · Reproduce with `bash testing/scripts/run_e2e.sh` (~3 min)

## Configuration

| | |
|---|---|
| Workload | One BERT-Base encoder layer, sequence length **16** |
| Simulation sizing | `NUM_PE_SIM = 16`, `MACS_PER_PE = 16`, `LANES = 32`, `BUS_ELEMS = 8` |
| DUT | `rtl/top/npe_top.sv` via `testing/e2e/tb_npe_top.sv` |
| Test | `testing/e2e/test_encoder.py` |
| Reference | `sw/compiler/build/golden.npz` (regenerated in `2e9d1b6`) |

## Results

| Measure | Value |
|---|---|
| HALT reached | yes |
| Instructions retired | 233 |
| Cycles to HALT | **1,463,261** |
| `X1_out` (16 × 768) | **bit-exact** vs golden |
| `X3_out` (16 × 768) | **bit-exact** vs golden |

**Status: FULL BERT ENCODER END-TO-END — PASS**

## Performance vs the analytical model

| | Cycles |
|---|---|
| Measured (RTL) | 1,463,261 |
| Predicted (`perf_model.predict_rtl_cycles(16)`) | 1,357,440 |
| **Ratio (measured / predicted)** | **1.08** |

The RTL takes 8% more cycles than the model predicts. That is the expected
direction: the v1 model does not account for dispatch and handshake overhead,
and the ICU dispatches strictly in order with no cross-engine overlap.

> **Correction.** An earlier version of this file reported a ratio of **0.79**
> against a predicted 1,847,040. That was a stale-parameter artifact, not a
> hardware result: `predict_rtl_cycles` defaulted to `num_pe=8, lanes=8` while
> the RTL sims at `NUM_PE_SIM=16` with a 512-bit VRF (32 lanes), so the model
> was sized for half the MMU width actually present. Fixed in `e008aae` — the
> model now derives its geometry from `config.py`, with a guard test that
> parses `npe_pkg.sv` and fails if the two drift again.

## Cross-validation

The result was obtained independently on two stacks:

| | zsaghir | guneet.matharu |
|---|---|---|
| cocotb | 2.0.1 | 1.9.2 |
| Verilator | 5.050 | 5.032 |
| Python | 3.12.4 | 3.14 |
| Cycles / instructions | 1,463,261 / 233 | 1,463,261 / 233 |

Identical counts on different major versions of cocotb and Verilator. The two
runs also straddle the `golden.npz` regeneration in `2e9d1b6` — zsaghir's
predates it, this one does not — which confirms the refined rsqrt table did not
perturb encoder output.

## Scope of this result

- **Sequence length 16 only.** Attention is O(L²) while the FFN is O(L), so
  seq-16 under-exercises the softmax path, the attention tile shapes, and the
  largest buffers relative to the plan's 64/128 contingency target. The model's
  L² terms are therefore calibrated at the point where they matter least.
- **One encoder layer**, not the 12-layer BERT-Base stack.
- **`NUM_PE_SIM = 16`**, not the paper's 128. This is a functional result; all
  paper-scale performance figures come from the analytical model, not from RTL.
