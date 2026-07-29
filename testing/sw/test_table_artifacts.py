# =====================================================================
# File:        testing/sw/test_table_artifacts.py
# Owner:       guneet.matharu
# Purpose:     golden-vs-truth guard on the SHIPPED PWL .hex artifacts —
#              the files the RTL actually reads, checked against float math
# Depends on:  sw/sim/{pwl,pwl_fixed}.py, sw/sim/tables/*.hex, numpy, pytest
# Integration: bash testing/scripts/run_sw.sh
# Tools:       python3 + pytest + numpy (no simulator)
# =====================================================================
"""
Closes a specific gap rather than duplicating existing coverage.

Every RTL test in this repo compares RTL against the software golden, and both
sides read the same .hex tables — so they agree bit-exactly on a value that may
be numerically wrong. Nothing in the RTL tiers can see a table-quality defect.

On the software side:
  - sw/sim/tests/test_pwl_fixed.py checks gelu/exp, but REGENERATES the knots
    via gen_knots() and validates those. It tests the generator, not the
    artifact, so a shipped .hex that drifted from the generator would pass.
  - sw/sim/tests/test_rsqrt_precision.py does load the shipped rsqrt.hex, and
    owns the tight operating-band spec (<=2.5% over 0.3..10) plus slope health
    and the workload-margin regression.

What is missing is an artifact-integrity check over ALL THREE shipped tables.
That is this file. It is deliberately a floor, not a precision spec: rsqrt's
in-band tightness stays with test_rsqrt_precision.py, which is where the
workload knowledge lives.

Error is measured per Q8.8 INPUT CODE against the correctly-rounded truth at
that same code. The hardware's input is already a code, so comparing
eval_fixed(c) to q(f(dq(c))) isolates table error from input quantization; a
continuous sweep blends the two and makes a steep function look broken when the
real limit is Q8.8's input resolution.

A code passes if EITHER bound holds — absolute <= ATOL_LSB, or relative <=
RTOL. Both are needed: absolute alone flags steep regions where a large output
carries proportionally tiny error, and relative alone flags near-zero outputs
where 1 LSB is a large fraction of a small value.
"""
import os
import sys

import numpy as np
import pytest

_SIM = os.path.abspath(os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "..", "sw", "sim"))
sys.path.insert(0, _SIM)

import pwl          # noqa: E402
import pwl_fixed    # noqa: E402

ATOL_LSB = 2        # Q8.8 codes
RTOL = 0.10         # 10% — a graceful-degradation floor, not the in-band spec
REL_GUARD = 16      # skip the relative test where |true| is this small

TABLES = [
    ("gelu",  pwl.gelu),
    ("exp",   pwl.fexp),
    ("rsqrt", pwl.rsqrt),
]


def _measure(name, fn):
    """Per-code error of the shipped table against float math."""
    table = pwl_fixed.hexfile_to_table(os.path.join(_SIM, "tables", f"{name}.hex"))
    nseg = int(table["nseg"])
    codes = np.arange(int(table["kx"][0]), int(table["kx"][nseg]) + 1, dtype=np.int64)

    got = pwl_fixed.eval_fixed(codes, table).astype(np.int64)
    ref = pwl_fixed.q(fn(pwl_fixed.dq(codes))).astype(np.int64)

    abs_err = np.abs(got - ref)
    rel_err = np.zeros(len(codes), dtype=float)
    big = np.abs(ref) >= REL_GUARD
    rel_err[big] = abs_err[big] / np.abs(ref[big])

    return table, codes, got, ref, abs_err, rel_err


@pytest.mark.parametrize("name,fn", TABLES, ids=[t[0] for t in TABLES])
def test_shipped_table_matches_math(name, fn):
    """The .hex the RTL loads tracks the true function across its whole domain."""
    _, codes, got, ref, abs_err, rel_err = _measure(name, fn)

    bad = np.flatnonzero(~((abs_err <= ATOL_LSB) | (rel_err <= RTOL)))
    if len(bad):
        w = bad[int(np.argmax(rel_err[bad]))]
        pytest.fail(
            f"{name}.hex: {len(bad)} of {len(codes)} codes exceed both bounds "
            f"(atol {ATOL_LSB} LSB, rtol {RTOL*100:.0f}%)\n"
            f"  worst: x={codes[w]/256:.4f} got {got[w]} true {ref[w]} "
            f"({abs_err[w]} LSB, {100*rel_err[w]:.1f}%)")


FLAT_TOL_LSB = 1    # a flat segment may differ from its endpoint by rounding only


@pytest.mark.parametrize("name,fn", TABLES, ids=[t[0] for t in TABLES])
def test_no_degenerate_interior_slopes(name, fn):
    """A flat segment is a defect only where the function actually moves.

    Zero slope alone is not a fault: these functions are genuinely flat at their
    domain ends, which is how the tables implement their clamps. gelu's first
    segment spans x=[-8,-4] where GELU is ~0, exp's spans x=[-11,-5.5], and the
    final segment of every table is the upper clamp.

    The fault is a flat segment whose OWN nodal values disagree — slope 0 while
    kv[i+1] != kv[i] means the segment cannot reach its own endpoint. That is
    exactly what left rsqrt with 41% relative error: slope[29]=0 across
    x=[50,100] while kv went 36 -> 26, a 10 LSB step the segment could not
    represent. The table was internally consistent to every RTL-vs-golden test,
    because both sides read the same broken ROM.

    Checking kv endpoints rather than float math makes this a self-consistency
    property: it needs no reference function and cannot drift from one.
    """
    table, *_ = _measure(name, fn)
    nseg = int(table["nseg"])

    bad = []
    for i in range(nseg):
        if int(table["slope"][i]) != 0:
            continue
        delta = int(table["kv"][i + 1]) - int(table["kv"][i])
        if abs(delta) > FLAT_TOL_LSB:
            bad.append((i, delta, int(table["kx"][i]) / 256,
                        int(table["kx"][i + 1]) / 256))

    assert not bad, "\n".join(
        [f"{name}.hex: flat segment(s) that must not be flat "
         f"(tol {FLAT_TOL_LSB} LSB):"] +
        [f"  seg {i}: slope 0 but kv moves {d:+d} LSB across x=[{lo:.3f}, {hi:.3f}]"
         for i, d, lo, hi in bad])
