# =====================================================================
# File:        testing/unit/test_adder_tree.py
# Owner:       guneet.matharu     // <-- commit this under YOUR git identity
# Purpose:     cocotb unit test for rtl/mmu/adder_tree.sv (j782yang's block)
# Depends on:  rtl/mmu/adder_tree.sv, cocotb, verilator
# Tools:       cocotb + verilator
# =====================================================================
"""
Drives the combinational reduction tree and checks SUM against a Python golden.
adder_tree has no clock/reset — it is purely combinational, so we just set the
input vector, let it settle, and compare. N and the input width are read from
the DUT so the test tracks the RTL defaults (N=16, IW=32) automatically.
Run from testing/unit:   make TEST=adder_tree
"""
import random

import cocotb
from cocotb.triggers import Timer

TRIALS = 64


@cocotb.test()
async def test_adder_tree(dut):
    N = len(dut.vin)            # number of inputs (RTL default 16)
    IW = len(dut.vin[0])        # input element width (RTL default 32)
    lo, hi = -(1 << (IW - 1)), (1 << (IW - 1)) - 1

    rng = random.Random(0xADDE)
    for _ in range(TRIALS):
        vals = [rng.randint(lo, hi) for _ in range(N)]
        for i in range(N):
            dut.vin[i].value = vals[i]
        await Timer(1, units="ns")     # combinational settle
        got = dut.sum.value.signed_integer
        exp = sum(vals)                # output grows clog2(N) bits -> no overflow
        assert got == exp, f"sum mismatch: got {got}, exp {exp}, vals={vals}"

    dut._log.info("adder_tree: balanced reduction matches golden over %d trials (N=%d, IW=%d)",
                  TRIALS, N, IW)
