# =====================================================================
# File:        sw/sim/bert_ref.py
# Owner:       akhatgar
# Purpose:     FP32 single-encoder BERT reference (the accuracy baseline)
# Depends on:  numpy; optionally HuggingFace transformers+torch for real
#              bert-base-uncased weights
# Integration: bert_ref_fixed.py runs the same computation in fixed point and
#              is graded against this; the e2e accuracy discussion compares
#              RTL output -> fixed golden -> this float baseline
# Tested by:   sw/sim/tests/test_bert_ref.py
# Tools:       pytest, numpy (+ transformers, optional)
# =====================================================================
"""
One BERT-Base encoder layer (paper Table 1 / section 3.2):
  Q,K,V projections -> per-head scaled-dot-product attention (scores/sqrt(64),
  softmax, context) -> output projection -> residual + LayerNorm ->
  FFN (W1 -> GELU -> W2) -> residual + LayerNorm.

Weights come from either:
  - "synthetic": deterministic small-scale random weights (no downloads; used
    by every automated test so CI never needs torch), or
  - "hf": HuggingFace bert-base-uncased layer 0 (run locally for the report's
    real-accuracy numbers; requires `pip install torch transformers`).
"""
import math

import numpy as np

H, HEADS, DH, F = 768, 12, 64, 3072


def gelu_f(x):
    from math import erf
    return 0.5 * x * (1.0 + np.vectorize(erf)(x / math.sqrt(2.0)))


def layernorm_f(x, g, b, eps=1e-5):
    mu = x.mean(axis=-1, keepdims=True)
    var = x.var(axis=-1, keepdims=True)
    return (x - mu) / np.sqrt(var + eps) * g + b


def softmax_f(x):
    e = np.exp(x - x.max(axis=-1, keepdims=True))
    return e / e.sum(axis=-1, keepdims=True)


def load_weights(source="synthetic", seq_len=64, seed=0, hidden=H):
    """Returns dict: X, Wq,bq, Wk,bk, Wv,bv, Wo,bo, W1,b1, W2,b2, ln1_g/b, ln2_g/b."""
    if source == "synthetic":
        r = np.random.RandomState(seed)
        s = 0.05   # keeps activations comfortably inside Q8.8
        w = {
            "X":  r.uniform(-1, 1, (seq_len, hidden)),
            "Wq": r.normal(0, s, (hidden, hidden)), "bq": r.normal(0, s, hidden),
            "Wk": r.normal(0, s, (hidden, hidden)), "bk": r.normal(0, s, hidden),
            "Wv": r.normal(0, s, (hidden, hidden)), "bv": r.normal(0, s, hidden),
            "Wo": r.normal(0, s, (hidden, hidden)), "bo": r.normal(0, s, hidden),
            "W1": r.normal(0, s, (hidden, F)),      "b1": r.normal(0, s, F),
            "W2": r.normal(0, s, (F, hidden)),      "b2": r.normal(0, s, hidden),
            "ln1_g": r.uniform(0.8, 1.2, hidden), "ln1_b": r.normal(0, 0.05, hidden),
            "ln2_g": r.uniform(0.8, 1.2, hidden), "ln2_b": r.normal(0, 0.05, hidden),
        }
        return w
    if source == "hf":
        from transformers import BertModel   # heavyweight import, local runs only
        import torch
        m = BertModel.from_pretrained("bert-base-uncased")
        lyr = m.encoder.layer[0]
        sd = {k: v.detach().numpy() for k, v in lyr.state_dict().items()}
        r = np.random.RandomState(seed)
        return {
            "X":  r.uniform(-1, 1, (seq_len, H)),     # representative input
            "Wq": sd["attention.self.query.weight"].T, "bq": sd["attention.self.query.bias"],
            "Wk": sd["attention.self.key.weight"].T,   "bk": sd["attention.self.key.bias"],
            "Wv": sd["attention.self.value.weight"].T, "bv": sd["attention.self.value.bias"],
            "Wo": sd["attention.output.dense.weight"].T, "bo": sd["attention.output.dense.bias"],
            "W1": sd["intermediate.dense.weight"].T,   "b1": sd["intermediate.dense.bias"],
            "W2": sd["output.dense.weight"].T,         "b2": sd["output.dense.bias"],
            "ln1_g": sd["attention.output.LayerNorm.weight"],
            "ln1_b": sd["attention.output.LayerNorm.bias"],
            "ln2_g": sd["output.LayerNorm.weight"],
            "ln2_b": sd["output.LayerNorm.bias"],
        }
    raise ValueError(source)


def encoder_forward(w):
    """Run the encoder; returns every intermediate (the float answer key)."""
    X = w["X"]
    heads = X.shape[1] // DH
    out = {"X": X}
    Q = X @ w["Wq"] + w["bq"]
    K = X @ w["Wk"] + w["bk"]
    V = X @ w["Wv"] + w["bv"]
    out.update(Q=Q, K=K, V=V)
    Z = np.zeros_like(X)
    out["S"], out["P"] = [], []
    for h in range(heads):
        sl = slice(h * DH, (h + 1) * DH)
        S = (Q[:, sl] @ K[:, sl].T) / math.sqrt(DH)
        P = softmax_f(S)
        Z[:, sl] = P @ V[:, sl]
        out["S"].append(S)
        out["P"].append(P)
    out["Z"] = Z
    O = Z @ w["Wo"] + w["bo"]
    X1 = layernorm_f(O + X, w["ln1_g"], w["ln1_b"])
    Hpre = X1 @ w["W1"] + w["b1"]
    Hact = gelu_f(Hpre)
    X2 = Hact @ w["W2"] + w["b2"]
    X3 = layernorm_f(X2 + X1, w["ln2_g"], w["ln2_b"])
    out.update(O=O, X1=X1, Hpre=Hpre, Hact=Hact, X2=X2, X3=X3)
    return out
