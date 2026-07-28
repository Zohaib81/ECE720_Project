# =====================================================================
# File:        sw/sim/tests/test_pwl_fixed.py
# Owner:       akhatgar
# Purpose:     regression tests for the fixed-point PWL table builder/evaluator
#              (covers the knot-capacity off-by-one and the hex round-trip)
# Depends on:  sw/sim/pwl.py, sw/sim/pwl_fixed.py, numpy, pytest
# Tools:       pytest, numpy
# =====================================================================
"""Run from sw/:  python -m pytest sim/tests -q"""
import os
import sys

import numpy as np
import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))  # -> sw/sim
import pwl          # noqa: E402
import pwl_fixed    # noqa: E402

# (name, fn, range, float-err target, segment budget, fixed-point error bound)
SPECS = [
    ("gelu",  pwl.gelu,  (-8.0, 8.0),       0.004, 30, 0.03),
    ("exp",   pwl.fexp,  (-11.0, 0.0),      0.004, 30, 0.03),
    ("rsqrt", pwl.rsqrt, (0.125, 32.0),     0.02,  31, 0.06),
]


@pytest.mark.parametrize("name,fn,rng,err,segs,bound", SPECS)
def test_fixed_table_error_bound(name, fn, rng, err, segs, bound):
    rel = (name == "rsqrt")   # rsqrt fits on relative error (see gen_knot_tables)
    kx, kv = pwl.gen_knots(fn, x_range=rng, max_err=err, max_segments=segs, rel=rel)
    t = pwl_fixed.build_table(kx, kv)
    xs = np.linspace(rng[0], rng[1], 4001)
    got = pwl_fixed.dq(pwl_fixed.eval_fixed(pwl_fixed.q(xs), t))
    assert np.max(np.abs(got - fn(xs))) <= bound, f"{name} over bound"


def test_hexfile_roundtrip(tmp_path):
    kx, kv = pwl.gen_knots(pwl.gelu, x_range=(-8.0, 8.0), max_err=0.004, max_segments=30)
    t = pwl_fixed.build_table(kx, kv)
    p = tmp_path / "t.hex"
    pwl_fixed.table_to_hexfile(t, str(p))
    t2 = pwl_fixed.hexfile_to_table(str(p))
    assert t2["nseg"] == t["nseg"]
    assert np.array_equal(t2["kx"], t["kx"])
    assert np.array_equal(t2["kv"], t["kv"])
    assert np.array_equal(t2["slope"], t["slope"])


def test_capacity_assert_on_overflow():
    """A table needing more knots than capacity must RAISE, not silently truncate."""
    kx = np.linspace(-8.0, 8.0, 40)        # 40 distinct knots -> 39 segments
    kv = kx.copy()
    with pytest.raises(AssertionError):
        pwl_fixed.build_table(kx, kv, max_segs=32)


def test_max_capacity_is_usable_and_in_bounds():
    """Exactly capacity (max_segs-1 segments => max_segs knots) must build and
    evaluate without an out-of-range knot index (the bug s22hua flagged)."""
    ms = 32
    kx = np.linspace(-8.0, 8.0, ms)        # ms distinct knots -> ms-1 segments
    kv = kx ** 2
    t = pwl_fixed.build_table(kx, kv, max_segs=ms)
    assert t["nseg"] == ms - 1
    y = pwl_fixed.eval_fixed(pwl_fixed.q(np.linspace(-8.0, 8.0, 200)), t)  # uses kx[nseg]
    assert y.min() >= -32768 and y.max() <= 32767
