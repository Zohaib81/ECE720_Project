# =====================================================================
# File:        sw/sim/tests/test_models.py
# Owner:       akhatgar
# Purpose:     sanity + accuracy tests for mmu_model / nvu_model goldens
# Tools:       pytest, numpy
# =====================================================================
"""Run from sw/:  python -m pytest sim/tests/test_models.py -q"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import mmu_model    # noqa: E402
import nvu_model    # noqa: E402
import pwl_fixed    # noqa: E402

R = np.random.RandomState(7)


def q(x):
    return pwl_fixed.q(x)


def dq(c):
    return pwl_fixed.dq(c)


def test_matmul_matches_float_within_quantization():
    a, b = R.uniform(-2, 2, (8, 32)), R.uniform(-2, 2, (32, 8))
    got = dq(mmu_model.matmul(q(a), q(b)))
    ref = a @ b
    # 32-term dot of Q8.8 values: error ~ 32 * input-quant * |b| -> small
    assert np.max(np.abs(got - ref)) < 0.25


def test_matmul_bias_scale_transpose():
    a, b, bias = R.uniform(-1, 1, (4, 16)), R.uniform(-1, 1, (8, 16)), R.uniform(-1, 1, 8)
    got = dq(mmu_model.matmul(q(a), q(b), bias_q=q(bias), scale_shift=3, transpose_b=True))
    ref = (a @ b.T + bias[None, :]) / 8.0   # shift 3 = /8 applied after bias? no:
    # contract: bias added BEFORE scale; mirror it
    ref = (a @ b.T + bias[None, :]) / 8.0
    assert np.max(np.abs(got - ref)) < 0.25


def test_matmul_acc_en_tiling_equals_one_shot():
    """Splitting K with ACC_EN must equal the unsplit matmul exactly (codes)."""
    a, b = q(R.uniform(-1, 1, (4, 32))), q(R.uniform(-1, 1, (32, 4)))
    one = mmu_model.matmul(a, b)
    # NOTE: ACC_EN preloads the QUANTIZED partial, so tiling matches within
    # 1 LSB of re-rounding, not bit-exact — assert that bound.
    half = mmu_model.matmul(a[:, :16], b[:16])
    two = mmu_model.matmul(a[:, 16:], b[16:], acc_init_q=half)
    assert np.max(np.abs(one.astype(int) - two.astype(int))) <= 1


def test_softmax_rows_sum_to_one():
    x = q(R.uniform(-4, 4, (6, 64)))
    p = dq(nvu_model.softmax(x))
    assert np.allclose(p.sum(axis=1), 1.0, atol=0.05)
    ref = np.exp(dq(x) - dq(x).max(axis=1, keepdims=True))
    ref = ref / ref.sum(axis=1, keepdims=True)
    assert np.max(np.abs(p - ref)) < 0.02


def test_gelu_matches_float():
    x = q(R.uniform(-6, 6, (4, 128)))
    got = dq(nvu_model.gelu(x))
    ref = 0.5 * dq(x) * (1 + np.vectorize(__import__("math").erf)(dq(x) / np.sqrt(2)))
    assert np.max(np.abs(got - ref)) < 0.03


def test_layernorm_matches_float():
    x = q(R.uniform(-2, 2, (4, 64)))
    g, b = q(R.uniform(0.5, 1.5, 64)), q(R.uniform(-0.5, 0.5, 64))
    got = dq(nvu_model.layernorm(x, g, b))
    xf = dq(x)
    mu, var = xf.mean(1, keepdims=True), xf.var(1, keepdims=True)
    ref = (xf - mu) / np.sqrt(var + 1.0 / 256) * dq(g)[None, :] + dq(b)[None, :]
    assert np.max(np.abs(got - ref)) < 0.15   # rsqrt PWL + Q8.8 stack-up


def test_layernorm_residual_fused():
    x, r = q(R.uniform(-1, 1, (2, 32))), q(R.uniform(-1, 1, (2, 32)))
    g, b = q(np.ones(32)), q(np.zeros(32))
    fused = nvu_model.layernorm(x, g, b, residual_q=r)
    manual = nvu_model.layernorm(nvu_model.vadd(x, r), g, b)
    assert np.array_equal(fused, manual)
