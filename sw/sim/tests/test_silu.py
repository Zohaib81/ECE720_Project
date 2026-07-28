# =====================================================================
# File:        sw/sim/tests/test_silu.py
# Owner:       akhatgar
# Purpose:     extensibility-demo gate — the SiLU table (a nonlinearity the
#              paper never implemented) meets the same quality bar as the
#              built-in tables, using the unchanged PWL machinery
# Depends on:  sw/sim/gen_aux_silu.py output (tables/silu.hex), pwl_fixed
# Tools:       pytest, numpy
# =====================================================================
"""Run from sw/:  python -m pytest sim/tests -q"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import pwl_fixed  # noqa: E402

TABLE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                     "tables", "silu.hex")


def silu(x):
    x = np.asarray(x, dtype=np.float64)
    return x / (1.0 + np.exp(-x))


def test_silu_table_exists_and_wellformed():
    t = pwl_fixed.hexfile_to_table(TABLE)
    assert 0 < t["nseg"] <= 31
    kx = t["kx"][: t["nseg"] + 1]
    assert np.all(np.diff(kx) > 0), "knots must be strictly increasing"


def test_silu_error_bound():
    """Same bar as the built-in tables: worst |err| under 0.03 across the domain."""
    t = pwl_fixed.hexfile_to_table(TABLE)
    xs = np.linspace(-8.0, 8.0, 4001)
    got = pwl_fixed.dq(pwl_fixed.eval_fixed(pwl_fixed.q(xs), t))
    assert float(np.max(np.abs(got - silu(xs)))) <= 0.03


def test_silu_seams_and_clamp():
    """Knot seams exact and the clamp segment behaves like the other tables."""
    t = pwl_fixed.hexfile_to_table(TABLE)
    n, kx, kv = t["nseg"], t["kx"], t["kv"]
    for i in range(n + 1):
        assert int(pwl_fixed.eval_fixed(np.array([kx[i]]), t)[0]) == kv[i]
    assert int(pwl_fixed.eval_fixed(np.array([32767]), t)[0]) == kv[n]
    assert int(pwl_fixed.eval_fixed(np.array([-32768]), t)[0]) == kv[0]
