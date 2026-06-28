# =====================================================================
# File:        sw/sim/tests/test_bert_ref.py
# Owner:       akhatgar
# Purpose:     the fixed-point golden must track the float encoder closely
#              (the paper's "no accuracy loss" claim, section 4.2.2/5.5)
# Tools:       pytest, numpy
# =====================================================================
"""Run from sw/:  python -m pytest sim/tests/test_bert_ref.py -q  (seq 16 for speed)"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import bert_ref         # noqa: E402
import bert_ref_fixed   # noqa: E402
import pwl_fixed        # noqa: E402

SEQ = 16


def setup_module(m):
    m.w = bert_ref.load_weights("synthetic", seq_len=SEQ, seed=0)
    m.ref = bert_ref.encoder_forward(m.w)
    m.wq, m.gold = bert_ref_fixed.run_from_float(m.w)


def _err(name, fixed, ref):
    e = np.max(np.abs(pwl_fixed.dq(np.asarray(fixed)) - ref))
    return e


def test_projections_close():
    mod = sys.modules[__name__]
    assert _err("Q", np.concatenate(mod.gold["Qh"], 1), mod.ref["Q"]) < 0.15


def test_attention_probs_close():
    mod = sys.modules[__name__]
    for h in (0, 5, 11):
        assert _err("P", mod.gold["Ph"][h], mod.ref["P"][h]) < 0.05


def test_ffn_and_output_close():
    mod = sys.modules[__name__]
    assert _err("Hact", mod.gold["Hact"], mod.ref["Hact"]) < 0.25
    assert _err("X3", mod.gold["X3"], mod.ref["X3"]) < 0.35


def test_output_correlation():
    """Cosine similarity of the final encoder output vs float — the headline
    accuracy number for the report."""
    mod = sys.modules[__name__]
    a = pwl_fixed.dq(mod.gold["X3"]).flatten()
    b = mod.ref["X3"].flatten()
    cos = float(a @ b / (np.linalg.norm(a) * np.linalg.norm(b)))
    assert cos > 0.995, f"cosine {cos}"
