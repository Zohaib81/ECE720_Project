# =====================================================================
# File:        testing/unit/test_vcu_shift.py
# Owner:       guneet.matharu
# Purpose:     cocotb unit test for rtl/nvu/vcu_shift.sv
# Depends on:  rtl/nvu/vcu_shift.sv, cocotb, verilator
# Tools:       cocotb + verilator
# =====================================================================
"""
Drives vector shifter and checks SHL (logical left) and ASHR (arithmetic
right) against a Python golden, per lane, across every shift amount 0..W-1. The
golden mirrors SV semantics: left shifts wrap to W bits, right shifts preserve
sign. Build params from the Makefile: LANES=8, W=16.
Run from testing/unit:   make TEST=shift"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

LANES = 8     # MUST match COMPILE_ARGS -GLANES in the Makefile
W = 16        # MUST match COMPILE_ARGS -GW

OP_SHL, OP_ASHR = 0, 1


def _wrap(x):
    """truncate to W bits, interpret signed (matches SV left-shift overflow)."""
    x &= (1 << W) - 1
    return x - (1 << W) if x & (1 << (W - 1)) else x


def golden(op, a, amt):
    if op == OP_SHL:
        return _wrap(a << amt)
    return a >> amt            # Python >> on signed = arithmetic floor == SV >>>


@cocotb.test()
async def test_vcu_shift(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    dut.rst_n.value = 0
    dut.in_valid.value = 0
    dut.op.value = 0
    dut.shamt.value = 0
    for i in range(LANES):
        dut.vin[i].value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    rng = random.Random(0x5111)
    for op in (OP_SHL, OP_ASHR):
        for amt in range(0, W):                    # 0 .. W-1
            A = [rng.randint(-(1 << (W - 1)), (1 << (W - 1)) - 1) for _ in range(LANES)]
            for i in range(LANES):
                dut.vin[i].value = A[i]
            dut.op.value = op
            dut.shamt.value = amt
            dut.in_valid.value = 1
            await RisingEdge(dut.clk)
            await Timer(1, units="ns")
            assert int(dut.out_valid.value) == 1
            for i in range(LANES):
                got = dut.y[i].value.signed_integer
                exp = golden(op, A[i], amt)
                assert got == exp, f"op={op} shamt={amt} lane {i}: got {got}, exp {exp} (vin={A[i]})"

    dut._log.info("vcu_shift: SHL and ASHR match golden across all shift amounts")
