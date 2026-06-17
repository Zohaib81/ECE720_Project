# =====================================================================
# File:        testing/unit/test_pe.py
# Owner:       guneet.matharu     // <-- commit this under YOUR git identity
# Purpose:     cocotb unit test for rtl/mmu/pe.sv (j782yang's block)
# Depends on:  rtl/common/npe_pkg.sv, rtl/mmu/{adder_tree,mac,pe}.sv
# Tools:       cocotb + verilator
# =====================================================================
"""
Drives one processing element (16 MAC products -> adder tree -> accumulator) and
checks the running accumulator vs a Python golden over random K-element chunks.
The RTL accumulate is:  if en -> (clr ? 0 : acc) + sum_i a[i]*b[i]  (else hold),
wrapping mod 2^ACC_W. K, operand width, and ACC_W are read from the DUT.
Run from testing/unit:   make TEST=pe
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

CHUNKS = 64


def _wrap(x, bits):
    """two's-complement wrap to `bits` bits (matches the RTL accumulator)."""
    x &= (1 << bits) - 1
    return x - (1 << bits) if x & (1 << (bits - 1)) else x


@cocotb.test()
async def test_pe(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    K = len(dut.a)             # MACs per PE (RTL default 16)
    W = len(dut.a[0])          # operand width (ELEM_W)
    ACC_W = len(dut.acc)       # accumulator width
    lo, hi = -(1 << (W - 1)), (1 << (W - 1)) - 1

    # reset (async active-low)
    dut.rst_n.value = 0
    dut.en.value = 0
    dut.clr.value = 0
    for i in range(K):
        dut.a[i].value = 0
        dut.b[i].value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    rng = random.Random(0x9E)
    acc_model = 0
    for _ in range(CHUNKS):
        A = [rng.randint(lo, hi) for _ in range(K)]
        B = [rng.randint(lo, hi) for _ in range(K)]
        en = rng.randint(0, 1)
        clr = rng.randint(0, 1)
        for i in range(K):
            dut.a[i].value = A[i]
            dut.b[i].value = B[i]
        dut.en.value = en
        dut.clr.value = clr

        await RisingEdge(dut.clk)        # acc registers this chunk
        if en:                           # when en=0 the accumulator holds (clr ignored)
            dot = sum(A[i] * B[i] for i in range(K))
            base = 0 if clr else acc_model
            acc_model = _wrap(base + dot, ACC_W)
        await Timer(1, units="ns")
        assert dut.acc.value.signed_integer == acc_model, \
            f"acc: got {dut.acc.value.signed_integer}, exp {acc_model} (en={en}, clr={clr})"

    dut._log.info("pe: accumulator matches golden over %d chunks (K=%d, W=%d, ACC_W=%d)",
                  CHUNKS, K, W, ACC_W)
