# =====================================================================
# File:        sw/sim/tests/test_pwl.py
# Owner:       akhatgar
# Purpose:     verify the PWL tables approximate gelu/exp/rsqrt under a bound
# Depends on:  sw/sim/pwl.py, numpy, pytest
# Integration: this is the accuracy gate for the approximation the RTL reuses
# Tested by:   itself (pytest)
# Tools:       pytest, numpy
# =====================================================================
"""Run from sw/:  python -m pytest sim/tests -q"""
import os
import sys

import numpy as np
import pytest

# Make `import pwl` work no matter where pytest is invoked from.
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))  # -> sw/sim
import pwl  # noqa: E402


@pytest.mark.parametrize("func, bound", [("gelu", 2e-2), ("exp", 5e-2), ("rsqrt", 5e-2)])
def test_pwl_under_error_bound(func, bound):
    """Non-uniform PWL must approximate each nonlinearity under the bound with a
    small number of segments (paper §4.2.2: tiny tables suffice)."""
    kx, kv = pwl.gen_knots(func, max_err=bound * 0.5, max_segments=24)
    err = pwl.max_error(func, kx, kv)
    assert err <= bound, f"{func}: max err {err:.4e} > {bound} ({len(kx) - 1} segments)"
    assert (len(kx) - 1) <= 24


def test_pwl_exact_at_knots():
    """At the knots themselves the interpolation returns the nodal values exactly."""
    kx, kv = pwl.gen_knots("gelu")
    np.testing.assert_allclose(pwl.eval_pwl(kx, kx, kv), kv, atol=1e-9)


def test_knots_strictly_increasing():
    for func in ("gelu", "exp", "rsqrt"):
        kx, _ = pwl.gen_knots(func)
        assert np.all(np.diff(kx) > 0), f"{func} knots not strictly increasing"


def test_clamps_outside_range():
    """Inputs past the table ends clamp to the end segments (no blow-up)."""
    kx, kv = pwl.gen_knots("gelu", x_range=(-4.0, 4.0))
    lo = pwl.eval_pwl(np.array([-100.0]), kx, kv)[0]
    hi = pwl.eval_pwl(np.array([100.0]), kx, kv)[0]
    assert np.isclose(lo, kv[0]) and np.isclose(hi, kv[-1])


def test_fixed_hex_width():
    """Exported hex values are the right nibble width for $readmemh."""
    kx, kv = pwl.gen_knots("gelu")
    hexes = pwl.to_fixed_hex(kv, frac_bits=8, total_bits=16)
    assert all(len(h) == 4 for h in hexes)  # 16 bits -> 4 hex nibbles
