# =====================================================================
# File:        testing/unit/test_scu.py
# Owner:       guneet.matharu
# Purpose:     cocotb unit test for rtl/nvu/scu.sv (scalar compute unit)
# Depends on:  rtl/common/npe_pkg.sv, rtl/nvu/scu.sv, cocotb, verilator
# Integration: run from testing/unit:   make TEST=scu
# Tools:       cocotb + verilator
# =====================================================================
"""
Drives the scalar compute unit and checks all three ops against Python goldens:

  SADD : out = a + b                      (wraps in SCALAR_W bits)
  SMUL : out = sat(round_half_up(a*b >> shamt))
  SDIV : out = (1 << 23) / a              (Q23 reciprocal; a <= 0 -> max positive)

SADD/SMUL complete one cycle after `start`; SDIV is multi-cycle (one quotient bit
per cycle, ~24 cycles) and holds `busy`. The do_op() helper polls `done`, so the
same helper drives every op regardless of latency.
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

SCALAR_W = 64
OP_SDIV, OP_SMUL, OP_SADD = 0, 1, 2      # mirror rtl/nvu/scu.sv


def _wrap(x, bits=SCALAR_W):
    """two's-complement wrap to `bits` bits (models the fixed-width adder)."""
    x &= (1 << bits) - 1
    return x - (1 << bits) if x & (1 << (bits - 1)) else x


def g_sadd(a, b):
    return _wrap(a + b)


def g_smul(a, b, sh):
    p = a * b
    # round-half-up then arithmetic shift (Python >> floors, matching SV >>>)
    r = p if sh == 0 else (p + (1 << (sh - 1))) >> sh
    # saturate into the signed SCALAR_W range
    return max(-(1 << (SCALAR_W - 1)), min((1 << (SCALAR_W - 1)) - 1, r))


def g_sdiv(a):
    # the RTL guards a <= 0 by saturating to max positive
    if a <= 0:
        return (1 << (SCALAR_W - 1)) - 1
    return (1 << 23) // a                 # floor, matching restoring division


async def do_op(dut, op, a, b=0, shamt=0):
    """Issue one operation and return `out` once `done` pulses."""
    while int(dut.busy.value) == 1:       # wait until idle (safe back-to-back)
        await RisingEdge(dut.clk)
    dut.op.value = op
    dut.a.value = a & ((1 << SCALAR_W) - 1)
    dut.b.value = b & ((1 << SCALAR_W) - 1)
    dut.shamt.value = shamt
    dut.start.value = 1
    await RisingEdge(dut.clk)             # latch (SADD/SMUL also assert done here)
    dut.start.value = 0
    while int(dut.done.value) != 1:       # SDIV spins ~24 cycles; others exit at once
        await RisingEdge(dut.clk)
    await Timer(1, units="ns")
    return dut.out.value.signed_integer


@cocotb.test()
async def test_scu(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    dut.rst_n.value = 0
    dut.start.value = 0
    dut.op.value = 0
    dut.shamt.value = 0
    for _ in range(2):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    rng = random.Random(0x5C)

    # --- SADD ---
    for _ in range(20):
        a, b = rng.randint(-1000, 1000), rng.randint(-1000, 1000)
        got, exp = await do_op(dut, OP_SADD, a, b), g_sadd(a, b)
        assert got == exp, f"SADD a={a} b={b}: got {got}, exp {exp}"

    # --- SMUL at the shifts the microprograms use ---
    for sh in (0, 8, 23):
        for _ in range(10):
            a, b = rng.randint(-5000, 5000), rng.randint(-5000, 5000)
            got, exp = await do_op(dut, OP_SMUL, a, b, sh), g_smul(a, b, sh)
            assert got == exp, f"SMUL a={a} b={b} sh={sh}: got {got}, exp {exp}"

    # --- SDIV, including the a <= 0 guard ---
    for a in (1, 2, 3, 100, 8192, -5):
        got, exp = await do_op(dut, OP_SDIV, a), g_sdiv(a)
        assert got == exp, f"SDIV a={a}: got {got}, exp {exp}"

    dut._log.info("scu: SADD, SMUL (sh=0/8/23) and SDIV match golden")
