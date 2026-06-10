# =====================================================================
# File:        sw/sim/fixed_point.py
# Owner:       akhatgar
# Purpose:     fixed-point quantize / requantize / saturate for the golden model
# Depends on:  numpy  (frac-bit conventions in sim/config.py)
# Integration: used by bert_ref_fixed / mmu_model / nvu_model so the software
#              golden reproduces the RTL's exact fixed-point behavior. The widths
#              here are what the RTL datapath must match (MMU=16-bit, NVU 32/64).
# Tested by:   sw/sim/tests/test_fixed_point.py (pytest)
# Tools:       pytest, numpy
# =====================================================================
"""
Fixed-point arithmetic for the NPE golden model.

Hardware doesn't use floats — it uses scaled integers ("Qm.f": `total` bits, `frac`
of them fractional). The golden model must compute in the SAME fixed-point so its
output is bit-accurate to the RTL, which is what makes it a valid reference.

Key conventions (paper §4.1.3, §5.4):
  - the MMU writes 16-bit results (everything downstream reads 16-bit),
  - NVU intermediates widen to 32/64-bit (e.g. a layernorm variance sum) and then
    requantize back down — `requantize()` models that round-and-saturate step.

Functions operate on numpy arrays (or scalars) so they drop straight into the
vectorized reference model.
"""
import numpy as np


def _limits(total_bits, signed=True):
    if signed:
        return -(1 << (total_bits - 1)), (1 << (total_bits - 1)) - 1
    return 0, (1 << total_bits) - 1


def saturate(codes, total_bits, signed=True):
    """Clamp integer codes into the representable range of a `total_bits` word."""
    lo, hi = _limits(total_bits, signed)
    return np.clip(np.asarray(codes, dtype=np.int64), lo, hi).astype(np.int64)


def quantize(x, frac_bits, total_bits, signed=True):
    """Float -> fixed-point integer codes (round-to-nearest, then saturate)."""
    q = np.rint(np.asarray(x, dtype=np.float64) * (1 << frac_bits))
    return saturate(q, total_bits, signed)


def to_float(codes, frac_bits):
    """Fixed-point integer codes -> float (exact)."""
    return np.asarray(codes, dtype=np.float64) / float(1 << frac_bits)


def requantize(codes, frac_from, frac_to, total_bits, signed=True):
    """
    Rescale fixed-point codes from `frac_from` fractional bits to `frac_to`, then
    fit into a `total_bits` word. Right-shifts round to nearest (the hardware adds a
    half-LSB before truncating); left-shifts are exact. Models the MMU/NVU step of
    taking a wide accumulator down to the 16-bit output width.
    """
    c = np.asarray(codes, dtype=np.int64)
    if frac_to >= frac_from:
        scaled = c << (frac_to - frac_from)
    else:
        shift = frac_from - frac_to
        scaled = (c + (1 << (shift - 1))) >> shift   # round half up
    return saturate(scaled, total_bits, signed)


class FixedPoint:
    """Thin convenience wrapper carrying a value + its (total, frac) format."""

    __slots__ = ("codes", "total_bits", "frac_bits", "signed")

    def __init__(self, codes, total_bits, frac_bits, signed=True):
        self.codes = np.asarray(codes, dtype=np.int64)
        self.total_bits = total_bits
        self.frac_bits = frac_bits
        self.signed = signed

    @classmethod
    def from_float(cls, x, total_bits, frac_bits, signed=True):
        return cls(quantize(x, frac_bits, total_bits, signed), total_bits, frac_bits, signed)

    def to_float(self):
        return to_float(self.codes, self.frac_bits)

    def requantize(self, total_bits, frac_bits):
        new = requantize(self.codes, self.frac_bits, frac_bits, total_bits, self.signed)
        return FixedPoint(new, total_bits, frac_bits, self.signed)

    def __repr__(self):
        return f"FixedPoint(Q{self.total_bits - self.frac_bits}.{self.frac_bits}, {self.codes})"
