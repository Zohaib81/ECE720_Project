# =====================================================================
# File:        testing/unit/test_mac.py
# Owner:       guneet.matharu     // <-- commit this under YOUR git identity
# Purpose:     cocotb unit test for rtl/mmu/mac.sv (j782yang's block)
# Depends on:  rtl/common/npe_pkg.sv, rtl/mmu/mac.sv, cocotb, verilator
# Tools:       cocotb + verilator
# =====================================================================
"""
Drives the multiply-accumulate primitive and checks both outputs vs a Python golden:
  - prod : combinational a*b (exact, full width)
  - acc  : registered running sum, with clr (priority) and en control
The RTL accumulate is:  if clr -> 0;  else if en -> acc + prod  (wraps mod 2^ACC_W).
Operand width (ELEM_W=16) and accumulator width (ACC_W=48) are read from the DUT
so the test does not hard-code the package constants.
Run from testing/unit:   make TEST=mac
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

CYCLES = 200


def _wrap(x, bits):
    """two's-complement wrap to `bits` bits (matches the RTL accumulator)."""
    x &= (1 << bits) - 1
    return x - (1 << bits) if x & (1 << (bits - 1)) else x


@cocotb.test()
async def test_mac(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    W = len(dut.a)              # ELEM_W (operand width)
    ACC_W = len(dut.acc)        # accumulator width
    lo, hi = -(1 << (W - 1)), (1 << (W - 1)) - 1

    # reset (async active-low)
    dut.rst_n.value = 0
    dut.en.value = 0
    dut.clr.value = 0
    dut.a.value = 0
    dut.b.value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    rng = random.Random(0x3AC)
    acc_model = 0
    for _ in range(CYCLES):
        a = rng.randint(lo, hi)
        b = rng.randint(lo, hi)
        en = rng.randint(0, 1)
        clr = rng.randint(0, 1)
        dut.a.value = a
        dut.b.value = b
        dut.en.value = en
        dut.clr.value = clr

        # prod is combinational — check it before the clock edge
        await Timer(1, units="ns")
        assert dut.prod.value.signed_integer == a * b, \
            f"prod: got {dut.prod.value.signed_integer}, exp {a * b} (a={a}, b={b})"

        await RisingEdge(dut.clk)        # acc registers using current prod/en/clr
        if clr:                          # clr has priority over en (mirrors RTL)
            acc_model = 0
        elif en:
            acc_model = _wrap(acc_model + a * b, ACC_W)
        await Timer(1, units="ns")
        assert dut.acc.value.signed_integer == acc_model, \
            f"acc: got {dut.acc.value.signed_integer}, exp {acc_model} (en={en}, clr={clr})"

    dut._log.info("mac: prod and accumulator match golden over %d cycles (W=%d, ACC_W=%d)",
                  CYCLES, W, ACC_W)
