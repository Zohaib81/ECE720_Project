# =====================================================================
# File:        testing/unit/test_vcu_alu.py
# Owner:       guneet.matharu     
# Purpose:     cocotb unit test for rtl/nvu/vcu_alu.sv (Sean's block)
# Depends on:  rtl/nvu/vcu_alu.sv, cocotb, verilator
# Integration: runs via the Makefile in this folder (and later in CI)
# Tools:       cocotb + verilator (gtkwave for the dumped waveform)
# =====================================================================
"""
Drives Sean's vector ALU and checks every op against a Python golden, per lane.
Build params come from the Makefile: LANES=8, W=16 (kept small so sims are fast).
Run from testing/unit:   make            (this test is the default target)
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

LANES = 8     # MUST match COMPILE_ARGS -GLANES in the Makefile
W = 16        # MUST match COMPILE_ARGS -GW

# op encodings — mirror rtl/nvu/vcu_alu.sv exactly
OPS = {"ADD": 0, "SUB": 1, "MIN": 2, "MAX": 3, "EQ": 4, "GT": 5}


def _wrap(x):
    """two's-complement wrap to W bits (matches the RTL's wrapping add/sub)."""
    x &= (1 << W) - 1
    return x - (1 << W) if x & (1 << (W - 1)) else x


def golden(op, a, b):
    if op == "ADD": return _wrap(a + b)
    if op == "SUB": return _wrap(a - b)
    if op == "MIN": return a if a < b else b
    if op == "MAX": return a if a > b else b
    if op == "EQ":  return 1 if a == b else 0
    if op == "GT":  return 1 if a > b else 0
    raise ValueError(op)


@cocotb.test()
async def test_vcu_alu_all_ops(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    # reset
    dut.rst_n.value = 0
    dut.in_valid.value = 0
    dut.op.value = 0
    for i in range(LANES):
        dut.a[i].value = 0
        dut.b[i].value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    rng = random.Random(0xC0DE)
    for opname, opcode in OPS.items():
        A = [rng.randint(-128, 127) for _ in range(LANES)]
        B = [rng.randint(-128, 127) for _ in range(LANES)]
        for i in range(LANES):
            dut.a[i].value = A[i]
            dut.b[i].value = B[i]
        dut.op.value = opcode
        dut.in_valid.value = 1

        await RisingEdge(dut.clk)     # FF registers the result of these inputs
        await Timer(1, units="ns")    # let the registered outputs settle

        assert int(dut.out_valid.value) == 1, f"{opname}: out_valid not asserted"
        for i in range(LANES):
            got = dut.y[i].value.signed_integer
            exp = golden(opname, A[i], B[i])
            assert got == exp, f"{opname} lane {i}: got {got}, exp {exp} (a={A[i]}, b={B[i]})"

    dut._log.info("vcu_alu: all %d ops match golden across %d lanes", len(OPS), LANES)
