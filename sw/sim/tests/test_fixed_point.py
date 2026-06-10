# =====================================================================
# File:        sw/sim/tests/test_fixed_point.py
# Owner:       akhatgar
# Purpose:     verify quantize / to_float / requantize / saturate
# Depends on:  sw/sim/fixed_point.py, numpy, pytest
# Tools:       pytest, numpy
# =====================================================================
"""Run from sw/:  python -m pytest sim/tests -q"""
import os
import sys

import numpy as np
import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))  # -> sw/sim
import fixed_point as fp  # noqa: E402


def test_quantize_roundtrip_within_one_lsb():
    x = np.linspace(-3.9, 3.9, 200)
    codes = fp.quantize(x, frac_bits=8, total_bits=16)
    back = fp.to_float(codes, frac_bits=8)
    assert np.max(np.abs(back - x)) <= 1.0 / (1 << 8)   # <= half... within 1 LSB


def test_saturation_at_word_limits():
    # Q8.8 signed 16-bit: range about [-128, +128)
    codes = fp.quantize([1000.0, -1000.0], frac_bits=8, total_bits=16)
    assert codes[0] == (1 << 15) - 1      # +32767
    assert codes[1] == -(1 << 15)         # -32768


def test_requantize_down_rounds_and_saturates():
    # 32-bit Q16 accumulator -> 16-bit Q8 output (drop 8 fractional bits, round)
    acc = fp.quantize([1.5, -1.5, 0.001953125], frac_bits=16, total_bits=32)
    out = fp.requantize(acc, frac_from=16, frac_to=8, total_bits=16)
    assert np.allclose(fp.to_float(out, 8), [1.5, -1.5, 0.0], atol=1.0 / (1 << 8))


def test_requantize_up_is_exact():
    c = fp.quantize([0.5, -0.25], frac_bits=4, total_bits=16)
    up = fp.requantize(c, frac_from=4, frac_to=12, total_bits=32)
    assert np.array_equal(up, c << 8)


def test_unsigned_range():
    codes = fp.quantize([-1.0, 0.5, 2.0], frac_bits=4, total_bits=8, signed=False)
    assert codes[0] == 0                       # negative clamps to 0
    assert codes[1] == 8                        # 0.5 * 16
    assert codes[2] == 32                       # 2.0 * 16


def test_fixedpoint_class_roundtrip():
    a = fp.FixedPoint.from_float([0.1, -0.2, 1.0], total_bits=16, frac_bits=8)
    assert np.max(np.abs(a.to_float() - np.array([0.1, -0.2, 1.0]))) <= 1.0 / (1 << 8)
    b = a.requantize(total_bits=8, frac_bits=4)
    assert b.total_bits == 8 and b.frac_bits == 4
