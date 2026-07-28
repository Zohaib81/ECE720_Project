# =====================================================================
# File:        sw/sim/pwl.py
# Owner:       akhatgar
# Purpose:     non-uniform PWL: knot generation + Algorithm-1 interpolation
# Depends on:  numpy
# Integration: knot tables exported here are consumed by rtl/nvu/pwl_unit.sv
#              (via $readmemh) and by the golden NVU model -> single source of
#              truth for every nonlinear approximation (gelu / exp / rsqrt).
# Tested by:   sw/sim/tests/test_pwl.py (pytest)
# Tools:       pytest, numpy
# =====================================================================
"""
Non-uniform piecewise-linear (PWL) approximation of the smooth nonlinearities the
NPE needs (GELU for the FFN, exp for softmax, rsqrt for layernorm).

Why this file matters: the hardware does NOT build an exponential/sqrt circuit. It
approximates every nonlinearity with line segments (a line = one multiply + one
add, which hardware does cheaply). The segment endpoints ("knots") generated here
are the SAME numbers the RTL pwl_unit loads, so the golden model and the hardware
produce bit-for-bit the same approximate answer.

Paper: Khan et al., NPE (FPGA '21).
  - §4.2.1/§4.2.2 : non-uniform segmentation (dense where the curve bends, sparse
                    where it's ~linear). "even sub-optimal segmentation can result
                    in no accuracy loss" -> a simple adaptive bisection is enough.
  - Algorithm 1   : the 3-step evaluation (find segment -> fractional delta ->
                    (1-delta)*v[i-1] + delta*v[i]).
"""
import numpy as np
from math import erf

# ----------------------------------------------------------------------------
# Reference nonlinearities — the exact curves the PWL approximates.
# ----------------------------------------------------------------------------
_verf = np.vectorize(erf)

def gelu(x):
    """Exact GELU (erf form), the curve the FFN nonlinearity approximates."""
    x = np.asarray(x, dtype=np.float64)
    return 0.5 * x * (1.0 + _verf(x / np.sqrt(2.0)))

def fexp(x):
    """exp(); used inside softmax. Inputs are <= 0 because softmax subtracts max."""
    return np.exp(np.asarray(x, dtype=np.float64))

def rsqrt(x):
    """1/sqrt(x); used inside layernorm on the (positive) variance."""
    return 1.0 / np.sqrt(np.asarray(x, dtype=np.float64))

REF = {"gelu": gelu, "exp": fexp, "rsqrt": rsqrt}

# Provisional input ranges per function (v1; tune later against real BERT stats).
# These are intentionally NOT in the ISA — precision knobs live here, not in the
# instruction encoding.
DEFAULT_RANGE = {
    "gelu":  (-8.0, 8.0),    # GELU saturates to 0 / identity outside this
    "exp":   (-8.0, 0.0),    # softmax: x-max in (-inf, 0]; exp(-8) ~ 3e-4
    "rsqrt": (0.25, 4.0),    # layernorm variance(+eps) typically O(1)
}


# ----------------------------------------------------------------------------
# Knot generation: greedy adaptive bisection (non-uniform).
# ----------------------------------------------------------------------------
def _segment_error(f, x0, x1, n=65, rel=False):
    """Max error of a straight line vs f on [x0, x1] (absolute, or relative to
    |f| when rel=True — the right metric for functions spanning magnitudes,
    like rsqrt, where a fixed absolute error is huge relative to a small f)."""
    xs = np.linspace(x0, x1, n)
    ys = f(xs)
    lin = np.interp(xs, [x0, x1], [f(np.array([x0]))[0], f(np.array([x1]))[0]])
    err = np.abs(ys - lin)
    if rel:
        err = err / np.maximum(np.abs(ys), 1e-12)
    return float(np.max(err))


def gen_knots(func, x_range=None, max_err=1e-2, max_segments=16, rel=False):
    """
    Return (knots_x, knots_v): non-uniform knot abscissae and the function values
    at them. Starts from the two endpoints and repeatedly splits the worst segment
    at its midpoint until every segment is under `max_err` or we hit `max_segments`.

    `func` may be a name in REF ("gelu"/"exp"/"rsqrt") or a callable.
    """
    f = REF[func] if isinstance(func, str) else func
    if x_range is None:
        x_range = DEFAULT_RANGE[func if isinstance(func, str) else "gelu"]
    lo, hi = x_range
    knots = [float(lo), float(hi)]

    while (len(knots) - 1) < max_segments:
        worst_i, worst_e = -1, -1.0
        for i in range(len(knots) - 1):
            e = _segment_error(f, knots[i], knots[i + 1], rel=rel)
            if e > worst_e:
                worst_e, worst_i = e, i
        if worst_e <= max_err:
            break
        mid = 0.5 * (knots[worst_i] + knots[worst_i + 1])
        knots.insert(worst_i + 1, mid)

    kx = np.array(knots, dtype=np.float64)
    kv = f(kx)
    return kx, kv


# ----------------------------------------------------------------------------
# Evaluation: Algorithm 1 (vectorized).
# ----------------------------------------------------------------------------
def eval_pwl(x, kx, kv):
    """
    Piecewise-linear evaluation of the curve defined by (kx, kv) at point(s) x.
    Three steps, exactly as Algorithm 1:
      1. find the segment i such that kx[i] <= x < kx[i+1]
      2. delta = (x - kx[i]) / (kx[i+1] - kx[i])
      3. return (1-delta)*kv[i] + delta*kv[i+1]
    Inputs outside [kx[0], kx[-1]] are clamped to the end segments.
    """
    x = np.asarray(x, dtype=np.float64)
    xc = np.clip(x, kx[0], kx[-1])
    idx = np.searchsorted(kx, xc, side="right") - 1     # step 1
    idx = np.clip(idx, 0, len(kx) - 2)
    x0, x1 = kx[idx], kx[idx + 1]
    v0, v1 = kv[idx], kv[idx + 1]
    delta = (xc - x0) / (x1 - x0)                        # step 2
    return (1.0 - delta) * v0 + delta * v1               # step 3


def max_error(func, kx, kv, n=2001):
    """Worst-case abs error of the PWL table vs the reference over its range."""
    f = REF[func] if isinstance(func, str) else func
    xs = np.linspace(kx[0], kx[-1], n)
    return float(np.max(np.abs(f(xs) - eval_pwl(xs, kx, kv))))


# ----------------------------------------------------------------------------
# Export for the RTL: signed fixed-point hex tables for $readmemh.
# ----------------------------------------------------------------------------
def to_fixed_hex(arr, frac_bits=8, total_bits=16):
    """Quantize a float array to signed fixed-point and return $readmemh hex strings."""
    q = np.round(np.asarray(arr) * (1 << frac_bits)).astype(np.int64)
    lo, hi = -(1 << (total_bits - 1)), (1 << (total_bits - 1)) - 1
    q = np.clip(q, lo, hi)
    mask = (1 << total_bits) - 1
    return [format(int(v) & mask, "0{}x".format(total_bits // 4)) for v in q]


def export_hex(kx, kv, path, frac_bits=8, total_bits=16):
    """Write knot_x then knot_v as fixed-point hex, one value per line, for $readmemh."""
    xs = to_fixed_hex(kx, frac_bits, total_bits)
    vs = to_fixed_hex(kv, frac_bits, total_bits)
    with open(path, "w") as fh:
        fh.write("// knot_x ({} segments, Q{}.{})\n".format(len(kx) - 1, total_bits - frac_bits, frac_bits))
        fh.writelines(h + "\n" for h in xs)
        fh.write("// knot_v\n")
        fh.writelines(h + "\n" for h in vs)


if __name__ == "__main__":
    # Quick report: how many segments each function needs to hit a 1e-2 bound.
    for name in ("gelu", "exp", "rsqrt"):
        kx, kv = gen_knots(name, max_err=1e-2, max_segments=16)
        print("{:6s}: {:2d} segments, max abs err = {:.4e}".format(
            name, len(kx) - 1, max_error(name, kx, kv)))
