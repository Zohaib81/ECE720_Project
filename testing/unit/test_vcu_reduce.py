# =====================================================================
# File:        testing/unit/test_vcu_reduce.py
# Owner:       guneet.matharu
# Purpose:     cocotb unit test for rtl/nvu/vcu_reduce.sv (Sean's block)
# Depends on:  rtl/nvu/vcu_reduce.sv, cocotb, verilator
# Integration: runs via the Makefile in this folder (and later in CI)
# Tools:       cocotb + verilator
# =====================================================================
"""
Drives Sean's reduction unit and checks SUM and MAX against a Python golden.
Build params from the Makefile: LANES=8, W=16.
Run from testing/unit:   make TEST=reduce
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

LANES = 8     # MUST match COMPILE_ARGS -GLANES in the Makefile
W = 16        # MUST match COMPILE_ARGS -GW

OP_SUM, OP_MAX = 0, 1   # mirror rtl/nvu/vcu_reduce.sv


@cocotb.test()
async def test_vcu_reduce_sum_max(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    # reset
    dut.rst_n.value = 0
    dut.in_valid.value = 0
    dut.op.value = 0
    for i in range(LANES):
        dut.vin[i].value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    rng = random.Random(7)
    for op in (OP_SUM, OP_MAX):
        vals = [rng.randint(-100, 100) for _ in range(LANES)]
        for i in range(LANES):
            dut.vin[i].value = vals[i]
        dut.op.value = op
        dut.in_valid.value = 1

        await RisingEdge(dut.clk)
        await Timer(1, units="ns")

        assert int(dut.out_valid.value) == 1, f"op {op}: out_valid not asserted"
        got = dut.out.value.signed_integer
        exp = sum(vals) if op == OP_SUM else max(vals)
        assert got == exp, f"op={'SUM' if op == OP_SUM else 'MAX'}: got {got}, exp {exp}, vals={vals}"

    dut._log.info("vcu_reduce: SUM and MAX match golden")
