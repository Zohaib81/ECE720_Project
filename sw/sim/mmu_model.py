# =====================================================================
# File:        sw/sim/mmu_model.py
# Owner:       akhatgar
# Purpose:     bit-exact functional model of the MMU (the matmul golden)
# Depends on:  numpy (semantics shared with fixed_point.py conventions)
# Integration: testing/unit + integration tests compare rtl/mmu/* against
#              this; bert_ref_fixed.py calls it for every MATMUL instruction
# Tested by:   sw/sim/tests/test_models.py
# Tools:       pytest, numpy
# =====================================================================
"""
The MMU contract (paper section 5.3 five stages + section 5.4 quantization),
expressed as integer math the RTL must reproduce EXACTLY:

  inputs : a [M x K] int16 Q8.8, b [K x N] int16 Q8.8 (already in MIB)
  acc    : 48-bit accumulator, Q16.16 (products of two Q8.8)
  bias   : optional [N] int16 Q8.8, added as bias << 8 (Q16.16) before quantize
  scale  : optional arithmetic right shift by `shift` (the /sqrt(dk) of QK^T)
  quant  : out16 = saturate16( (acc + 128) >> 8 )   -- round-half-up to Q8.8
  ACC_EN : accumulate onto existing dst (dst << 8 pre-loaded into acc)

Order of post-processing: ACC preload -> sum of products -> +bias -> >>scale
-> round+saturate. (bias and scale never co-occur in BERT; order documented in
sw/docs/isa_spec.md section 3.2.)
"""
import numpy as np

FRAC = 8


def _sat16(x):
    return np.clip(x, -32768, 32767)


def matmul(a_q, b_q, bias_q=None, scale_shift=0, transpose_b=False,
           acc_init_q=None):
    """
    All inputs are int Q8.8 codes (numpy int arrays). Returns int16 Q8.8 codes.
      a_q [M x K], b_q [K x N] (or [N x K] if transpose_b), bias_q [N] or None,
      acc_init_q [M x N] or None (the ACC_EN preload).
    """
    a = np.asarray(a_q, dtype=np.int64)
    b = np.asarray(b_q, dtype=np.int64)
    if transpose_b:
        b = b.T
    acc = a @ b                                   # Q16.16, int64 is plenty wide
    if acc_init_q is not None:
        acc = acc + (np.asarray(acc_init_q, dtype=np.int64) << FRAC)
    if bias_q is not None:
        acc = acc + (np.asarray(bias_q, dtype=np.int64) << FRAC)[None, :]
    if scale_shift:
        acc = acc >> scale_shift                  # arithmetic shift (floor)
    out = (acc + (1 << (FRAC - 1))) >> FRAC       # round half up to Q8.8
    return _sat16(out)
