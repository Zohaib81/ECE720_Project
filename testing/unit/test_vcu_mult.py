# =====================================================================
# File:        testing/unit/test_vcu_mult.py
# Owner:       guneet.matharu
# Purpose:     cocotb unit test for rtl/nvu/vcu_mult.sv
# Depends on:  rtl/nvu/vcu_mult.sv, cocotb, verilator
# Tools:       cocotb + verilator
# =====================================================================
"""
Drives vector multiplier and checks each lane's product against a Python
golden. The result keeps the full 2W-bit product (no truncation), so the golden
is just an exact a*b per lane. Build params from the Makefile: LANES=8, W=16.
Run from testing/unit:   make TEST=mult"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

LANES = 8     # MUST match COMPILE_ARGS -GLANES in the Makefile
W = 16        # MUST match COMPILE_ARGS -GW


@cocotb.test()
async def test_vcu_mult(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    dut.rst_n.value = 0
    dut.in_valid.value = 0
    for i in range(LANES):
        dut.a[i].value = 0
        dut.b[i].value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    rng = random.Random(0xBEEF)
    for _ in range(8):
        A = [rng.randint(-(1 << (W - 1)), (1 << (W - 1)) - 1) for _ in range(LANES)]
        B = [rng.randint(-(1 << (W - 1)), (1 << (W - 1)) - 1) for _ in range(LANES)]
        for i in range(LANES):
            dut.a[i].value = A[i]
            dut.b[i].value = B[i]
        dut.in_valid.value = 1
        await RisingEdge(dut.clk)
        await Timer(1, units="ns")
        assert int(dut.out_valid.value) == 1
        for i in range(LANES):
            got = dut.y[i].value.signed_integer
            exp = A[i] * B[i]              # full 2W product, exact
            assert got == exp, f"lane {i}: got {got}, exp {exp} (a={A[i]}, b={B[i]})"

    dut._log.info("vcu_mult: full-precision products match golden")
