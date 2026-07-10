# =====================================================================
# File:        testing/unit/test_vcu_permute.py
# Owner:       guneet.matharu
# Purpose:     cocotb unit test for rtl/nvu/vcu_permute.sv
# Depends on:  rtl/nvu/vcu_permute.sv, cocotb, verilator
# Integration: run from testing/unit:   make TEST=permute
# Tools:       cocotb + verilator
# =====================================================================
"""
Drives the lane-permute block and checks ROTL / ROTR / REV against a Python
golden, exhaustively over every rotate amount. The permute is combinational into
a registered output (1-cycle latency), so we drive, clock once, then sample.
Build params from the Makefile: LANES=8, W=16.
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

LANES = 8     # MUST match COMPILE_ARGS -GLANES in the Makefile
W = 16        # MUST match COMPILE_ARGS -GW

# op encodings — mirror rtl/nvu/vcu_permute.sv
OP_ROTL, OP_ROTR, OP_REV = 0, 1, 2


def golden(op, a, amt):
    if op == OP_ROTL:
        return [a[(i + amt) % LANES] for i in range(LANES)]
    if op == OP_ROTR:
        return [a[(i + LANES - amt) % LANES] for i in range(LANES)]
    return [a[LANES - 1 - i] for i in range(LANES)]     # REV ignores amt


@cocotb.test()
async def test_vcu_permute(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    # reset
    dut.rst_n.value = 0
    dut.in_valid.value = 0
    dut.op.value = 0
    dut.amt.value = 0
    for i in range(LANES):
        dut.a[i].value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    rng = random.Random(0x5EE)
    lo, hi = -(1 << (W - 1)), (1 << (W - 1)) - 1

    for op in (OP_ROTL, OP_ROTR, OP_REV):
        for amt in range(LANES):
            A = [rng.randint(lo, hi) for _ in range(LANES)]
            for i in range(LANES):
                dut.a[i].value = A[i]
            dut.op.value = op
            dut.amt.value = amt
            dut.in_valid.value = 1

            await RisingEdge(dut.clk)      # registers the permuted result
            await Timer(1, units="ns")

            assert int(dut.out_valid.value) == 1, f"op={op} amt={amt}: out_valid low"
            exp = golden(op, A, amt)
            for i in range(LANES):
                got = dut.y[i].value.signed_integer
                assert got == exp[i], \
                    f"op={op} amt={amt} lane {i}: got {got}, exp {exp[i]} (a={A})"

    dut._log.info("vcu_permute: ROTL/ROTR/REV match golden across all %d amounts", LANES)
