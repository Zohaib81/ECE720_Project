# =====================================================================
# File:        sw/sim/tests/test_rsqrt_precision.py
# Owner:       akhatgar
# Purpose:     precision guards for the rsqrt table — RELATIVE error in the
#              operating band, graceful guard-band degradation, healthy slopes,
#              and a workload-margin regression tying the table domain to the
#              encoder's actual layernorm variance range
# Depends on:  tables/rsqrt.hex, pwl_fixed, bert_ref(_fixed)
# Tools:       pytest, numpy
# =====================================================================
"""Run from sw/:  python -m pytest sim/tests -q

Background: the layernorm rsqrt input is variance+eps. Measured across seq
16/32 and seeds, the encoder hits 0.38..9.1 real units. The table spans
[0.125, 32] — ~3x guard band on both ends — with segmentation driven by
RELATIVE error (absolute-error fitting quantized the wide tail's slopes to
0/-1, leaving up to 41% relative error that no RTL-vs-golden test could see,
since both sides read the same table)."""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import pwl_fixed  # noqa: E402
import bert_ref   # noqa: E402
import bert_ref_fixed  # noqa: E402

TDIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tables")


def _table():
    return pwl_fixed.hexfile_to_table(os.path.join(TDIR, "rsqrt.hex"))


def _rel_err(lo, hi, n=8001):
    t = _table()
    xs = np.linspace(lo, hi, n)
    got = pwl_fixed.dq(pwl_fixed.eval_fixed(pwl_fixed.q(xs), t))
    ref = 1.0 / np.sqrt(xs)
    return float(np.max(np.abs(got - ref) / ref))


def test_operating_band_relative_error():
    """Where layernorm actually lives (0.3..10): under 2.5% relative."""
    assert _rel_err(0.3, 10.0) <= 0.025


def test_full_domain_relative_error():
    """Across the whole guard-banded domain: bounded, graceful degradation."""
    t = _table()
    lo, hi = t["kx"][0] / 256.0, t["kx"][t["nseg"]] / 256.0
    assert _rel_err(lo, hi) <= 0.10


def test_no_degenerate_slopes():
    """Every interior segment has a nonzero, unsaturated slope — the failure
    mode of absolute-error fitting on this function."""
    t = _table()
    sl = t["slope"][: t["nseg"]]
    assert int(np.sum(sl == 0)) == 0
    assert int(np.sum((sl == -32768) | (sl == 32767))) == 0


def _encoder_ln_vars(seq=16, seed=0, eps=1):
    """The exact integer variance+eps values the encoder feeds to rsqrt."""
    def rq(x, sh):
        return (x + (1 << (sh - 1))) >> sh

    def s16(x):
        return np.clip(x, -32768, 32767)

    w = bert_ref.load_weights("synthetic", seq_len=seq, seed=seed)
    wq, g = bert_ref_fixed.run_from_float(w)
    out = []
    for x_q, res_q in ((g["O"], wq["X"]), (g["X2"], g["X1"])):
        x = s16(np.asarray(x_q, np.int64) + np.asarray(res_q, np.int64))
        n = x.shape[1]
        inv_n = (1 << 23) // n
        for r in range(x.shape[0]):
            row = x[r]
            mean = rq(int(row.sum()) * inv_n, 23)
            d = s16(row - mean)
            sq = s16(rq(d * d, 8))
            out.append(rq(int(sq.sum()) * inv_n, 23) + eps)
    return np.array(out)


def test_workload_stays_inside_the_margins():
    """Regression: the encoder's real variance range must sit well inside the
    table domain (>=2x margin both ends), so guard-band accuracy never becomes
    operating accuracy silently. If data/weights change and this fires, widen
    the domain in gen_knot_tables.py and regenerate."""
    t = _table()
    lo_code, hi_code = int(t["kx"][0]), int(t["kx"][t["nseg"]])
    v = _encoder_ln_vars()
    assert int(v.min()) >= 2 * lo_code, "variance floor too close to table bottom"
    assert int(v.max()) <= hi_code // 2, "variance ceiling too close to table top"
