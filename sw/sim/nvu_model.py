# =====================================================================
# File:        sw/sim/nvu_model.py
# Owner:       akhatgar
# Purpose:     bit-exact functional model of the NVU nonlinearities — mirrors
#              the microprograms in sw/compiler/microprograms/*.mprog step by
#              step (same integer ops, same order), so RTL == this, exactly.
# Depends on:  pwl_fixed.py + the frozen tables in sw/sim/tables/
# Integration: golden for testing/unit/test_nvu_*.py and integration/e2e;
#              bert_ref_fixed.py calls these for every NVU instruction
# Tested by:   sw/sim/tests/test_models.py (incl. accuracy vs float reference)
# Tools:       pytest, numpy
# =====================================================================
"""
Every function below is the integer-exact mirror of one microprogram:

  gelu      : per element, one PWL pass                       (gelu.mprog)
  softmax   : 3 passes per row — max-reduce; subtract+exp(PWL)+sum;
              recip = (1<<23)/sum then p = rnd((e*recip)>>15) (softmax.mprog)
  layernorm : 3 passes per row — sum; centered squares (VVMUL >>8, SATURATING)
              + mean via invN Q15 multiply; rsqrt(PWL) on var+eps;
              normalize, gamma/beta                           (layernorm.mprog)
  vadd      : saturating elementwise add                      (vadd.mprog)

If you change a microprogram you MUST change the matching function here (and
vice versa) — they are two renderings of the same algorithm. Note the variance
term saturation: (x-mu)^2 saturates at Q8.8 max (127.996) by design; document
in any accuracy discussion (golden and RTL share the behavior, so they match).
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pwl_fixed  # noqa: E402

FRAC = 8
TABLE_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "tables")
_tables = {}


def table(name):
    if name not in _tables:
        _tables[name] = pwl_fixed.hexfile_to_table(os.path.join(TABLE_DIR, f"{name}.hex"))
    return _tables[name]


def _sat16(x):
    return np.clip(x, -32768, 32767)


def _rq(x, sh):
    """round-half-up arithmetic shift (the hardware requantize convention)."""
    return (x + (1 << (sh - 1))) >> sh


def gelu(x_q):
    """[M x N] int16 Q8.8 -> int16 Q8.8 (one PWL pass per element)."""
    return pwl_fixed.eval_fixed(np.asarray(x_q, dtype=np.int64), table("gelu"))


def softmax(x_q):
    """Row-wise softmax on [M x N] Q8.8 codes; mirrors softmax.mprog exactly."""
    x = np.asarray(x_q, dtype=np.int64)
    out = np.zeros_like(x)
    for r in range(x.shape[0]):
        row = x[r]
        m = row.max()                                   # pass 1: VRED max
        e = pwl_fixed.eval_fixed(row - m, table("exp"))  # pass 2: VSSUB + VPWL
        s = int(e.sum())                                # pass 2: VRED sum (int32)
        recip = (1 << 23) // s                          # SDIV (truncating)
        out[r] = _sat16(_rq(e * recip, 15))             # pass 3: VSMUL >>15 (rounding)
    return out


def layernorm(x_q, gamma_q, beta_q, residual_q=None, eps_q=1):
    """
    Row-wise layernorm on [M x N] Q8.8 codes; mirrors layernorm.mprog exactly.
    gamma/beta: [N] Q8.8. residual added (saturating) before stats if given.
    eps_q: Q8.8 code added to variance (default 1 LSB).
    invN is computed at dispatch by the MPC prologue: s7 = (1<<23) // N (SDIV).
    """
    x = np.asarray(x_q, dtype=np.int64)
    g = np.asarray(gamma_q, dtype=np.int64)
    b = np.asarray(beta_q, dtype=np.int64)
    if residual_q is not None:
        x = _sat16(x + np.asarray(residual_q, dtype=np.int64))   # VALU add pass
    n = x.shape[1]
    inv_n = (1 << 23) // n               # MPC prologue: SDIV s7 = 2^23/N
    out = np.zeros_like(x)
    for r in range(x.shape[0]):
        row = x[r]
        s = int(row.sum())                                       # VRED sum, int32
        mean = _rq(s * inv_n, 23)                                # SMUL >>23 (rounding)
        d = _sat16(row - mean)                                   # VSSUB
        sq = _sat16(_rq(d * d, FRAC))                            # VVMUL >>8 (rounding, saturating!)
        ssq = int(np.sum(sq))                                    # VRED sum
        var = _rq(ssq * inv_n, 23) + eps_q                       # SMUL (rounding) + SADD eps
        rs = int(pwl_fixed.eval_fixed(np.array([var]), table("rsqrt"))[0])  # VBCAST+VPWL+VRED max
        norm = _sat16(_rq(d * rs, FRAC))                         # VSMUL >>8 (rounding)
        scaled = _sat16(_rq(norm * g, FRAC))                     # VVMUL >>8 (rounding, gamma)
        out[r] = _sat16(scaled + b)                              # VALU add (beta)
    return out


def vadd(a_q, b_q):
    """Saturating elementwise add (vadd.mprog)."""
    return _sat16(np.asarray(a_q, dtype=np.int64) + np.asarray(b_q, dtype=np.int64))
