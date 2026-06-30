# =====================================================================
# File:        sw/sim/bert_ref_fixed.py
# Owner:       akhatgar
# Purpose:     THE GOLDEN: the encoder computed exactly as the NPE executes it
#              — same op order as the compiled instruction stream, same Q8.8
#              quantization points, same MMU/NVU integer semantics
# Depends on:  mmu_model.py, nvu_model.py, pwl_fixed.py, bert_ref.py
# Integration: golden_dump.py serializes these tensors; the e2e RTL test
#              compares every intermediate against them BIT-EXACTLY; the
#              compiler (sw/compiler/encoder_program.py) emits the matching
#              instruction stream — op-for-op the same sequence as run() here
# Tested by:   sw/sim/tests/test_bert_ref.py (accuracy vs the float baseline)
# Tools:       pytest, numpy
# =====================================================================
"""
Execution layout (mirrors the compiler; per-head "head-major" tensors so every
matmul operand is contiguous — see encoder_program.py for the address map):

  per head h:  Qh = X*Wq_h + bq_h          MATMUL (bias)
               Kh, Vh likewise
               Sh = Qh*Kh^T >> 3           MATMUL (transpose_b, scale 3)
               Ph = softmax(Sh)            SOFTMAX
               Zh = Ph*Vh                  MATMUL
               O += Zh*Wo_h (+bo once)     MATMUL (acc_en; bias on h==0)
  X1   = layernorm(O + X)                  LAYERNORM (residual)
  Hpre = X1*W1 + b1                        MATMUL (bias)
  Hact = gelu(Hpre)                        GELU
  X2   = Hact*W2 + b2                      MATMUL (bias)
  X3   = layernorm(X2 + X1)                LAYERNORM (residual)

COPY instructions (MMEM -> MIB staging) are bit-lossless and therefore have no
quantization effect — they appear in the instruction stream, not here.
"""
import numpy as np

import bert_ref
import mmu_model
import nvu_model
import pwl_fixed

DH = bert_ref.DH


def quantize_weights(w):
    """Float weight dict -> Q8.8 code dict (the same codes the compiler packs)."""
    return {k: pwl_fixed.q(v) for k, v in w.items()}


def run(wq):
    """wq: quantized weight dict. Returns dict of int Q8.8 golden tensors."""
    X = wq["X"]
    L, hidden = X.shape
    heads = hidden // DH
    g = {"X": X}
    g["Qh"], g["Kh"], g["Vh"], g["Sh"], g["Ph"], g["Zh"] = [], [], [], [], [], []
    O = None
    for h in range(heads):
        sl = slice(h * DH, (h + 1) * DH)
        Qh = mmu_model.matmul(X, wq["Wq"][:, sl], bias_q=wq["bq"][sl])
        Kh = mmu_model.matmul(X, wq["Wk"][:, sl], bias_q=wq["bk"][sl])
        Vh = mmu_model.matmul(X, wq["Wv"][:, sl], bias_q=wq["bv"][sl])
        # scores: Kh stored [L x DH]; transpose_b reads it as Kh^T
        Sh = mmu_model.matmul(Qh, Kh, transpose_b=True, scale_shift=3)
        Ph = nvu_model.softmax(Sh)
        Zh = mmu_model.matmul(Ph, Vh)
        # output projection accumulates head contributions: O += Zh * Wo_h
        Wo_h = wq["Wo"][sl, :]                       # [DH x hidden], contiguous rows
        O = mmu_model.matmul(Zh, Wo_h,
                             bias_q=wq["bo"] if h == 0 else None,
                             acc_init_q=O)
        for name, t in (("Qh", Qh), ("Kh", Kh), ("Vh", Vh),
                        ("Sh", Sh), ("Ph", Ph), ("Zh", Zh)):
            g[name].append(t)
    g["O"] = O
    g["X1"] = nvu_model.layernorm(O, wq["ln1_g"], wq["ln1_b"], residual_q=X)
    g["Hpre"] = mmu_model.matmul(g["X1"], wq["W1"], bias_q=wq["b1"])
    g["Hact"] = nvu_model.gelu(g["Hpre"])
    g["X2"] = mmu_model.matmul(g["Hact"], wq["W2"], bias_q=wq["b2"])
    g["X3"] = nvu_model.layernorm(g["X2"], wq["ln2_g"], wq["ln2_b"],
                                  residual_q=g["X1"])
    return g


def run_from_float(w):
    """Convenience: float weights -> (quantized weights, golden tensors)."""
    wq = quantize_weights(w)
    return wq, run(wq)
