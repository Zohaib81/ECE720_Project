# =====================================================================
# File:        testing/common/golden_compare.py
# Owner:       guneet.matharu
# Purpose:     grade RTL outputs against the software golden model
# Depends on:  numpy
# Integration: called by every unit/integration test to check a DUT vs golden
# Tested by:   itself (run `python golden_compare.py` for the self-test)
# Tools:       numpy
# =====================================================================
"""
The core verification primitive: compare a DUT's output to the expected (golden)
values. Works on integer / fixed-point data (that's what the RTL produces), with an
absolute tolerance in LSBs so the hardware's allowed PWL/fixed-point approximation
error doesn't cause false failures.

Later this is what loads Akshit's golden tensors and checks a whole layer's output;
for the Week-1 unit tests the golden is computed inline, but `compare()` is the
shared grader everything funnels through.
"""
from __future__ import annotations

import numpy as np


def to_signed(vals, width):
    """Interpret raw unsigned register values as two's-complement signed `width`-bit."""
    a = np.asarray(vals, dtype=np.int64)
    m = 1 << width
    return np.where(a >= (1 << (width - 1)), a - m, a)


def compare(actual, golden, atol=0, name="cmp"):
    """
    Return (passed, worst_abs_err).
      actual, golden : array-likes of equal shape (ints)
      atol           : allowed absolute error per element, in LSBs
    Prints the worst mismatch when it fails, to make debugging quick.
    """
    a = np.asarray(actual, dtype=np.int64)
    g = np.asarray(golden, dtype=np.int64)
    if a.shape != g.shape:
        print(f"[{name}] SHAPE MISMATCH actual{a.shape} vs golden{g.shape}")
        return False, float("inf")
    diff = np.abs(a - g)
    worst = int(diff.max()) if diff.size else 0
    passed = bool(np.all(diff <= atol))
    if not passed:
        k = int(np.argmax(diff))
        print(f"[{name}] MISMATCH worst={worst} at flat idx {k}: "
              f"actual={int(a.flat[k])} golden={int(g.flat[k])} (atol={atol})")
    return passed, worst


if __name__ == "__main__":
    # self-test
    ok, w = compare([1, 2, 3], [1, 2, 3]);                 assert ok and w == 0
    ok, w = compare([10, 20], [10, 21], atol=1);           assert ok and w == 1
    ok, w = compare([10, 20], [10, 25], atol=1);           assert not ok and w == 5
    assert list(to_signed([0xFFFF, 1], 16)) == [-1, 1]
    print("golden_compare self-test: PASS")
