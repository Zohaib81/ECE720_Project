# =====================================================================
# File:        testing/unit/test_srf.py
# Owner:       guneet.matharu
# Purpose:     cocotb unit test for rtl/nvu/srf.sv (scalar register file)
# Depends on:  rtl/common/npe_pkg.sv, rtl/nvu/srf.sv, cocotb, verilator
# Integration: run from testing/unit:   make TEST=srf
# Tools:       cocotb + verilator
# =====================================================================
"""
Checks the scalar register file's two COMBINATIONAL read ports and its
synchronous write port against a Python shadow model.

Reads are continuous assigns (rdata0 = regs[raddr0]), so they are sampled after a
settle Timer with no clock edge. Writes and reset are synchronous, so they need a
rising edge. Register count is derived from the address port width.
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


@cocotb.test()
async def test_srf(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    NREGS = 2 ** len(dut.waddr)          # registers = 2^(address width)
    REG_W = len(dut.wdata)
    model = [0] * NREGS

    # reset (synchronous: only takes effect on clock edges)
    dut.rst_n.value = 0
    dut.wen.value = 0
    dut.raddr0.value = 0
    dut.raddr1.value = 0
    for _ in range(2):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    # write a random signed value into every register
    rng = random.Random(0x5F)
    lo, hi = -(1 << (REG_W - 1)), (1 << (REG_W - 1)) - 1
    for addr in range(NREGS):
        val = rng.randint(lo, hi)
        dut.wen.value = 1
        dut.waddr.value = addr
        dut.wdata.value = val & ((1 << REG_W) - 1)   # pack signed -> raw bits
        await RisingEdge(dut.clk)                    # synchronous write commits
        model[addr] = val
    dut.wen.value = 0

    # combinational read on both ports (no clock — outputs follow the addresses)
    for a0 in range(NREGS):
        a1 = (a0 * 7) % NREGS            # a different address, to prove the ports are independent
        dut.raddr0.value = a0
        dut.raddr1.value = a1
        await Timer(1, units="ns")
        got0 = dut.rdata0.value.signed_integer
        got1 = dut.rdata1.value.signed_integer
        assert got0 == model[a0], f"port0 addr {a0}: got {got0}, exp {model[a0]}"
        assert got1 == model[a1], f"port1 addr {a1}: got {got1}, exp {model[a1]}"

    dut._log.info("srf: %d regs, dual combinational read + sync write match model", NREGS)
