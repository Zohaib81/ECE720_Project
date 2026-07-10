# =====================================================================
# File:        testing/unit/test_vrf.py
# Owner:       guneet.matharu
# Purpose:     cocotb unit test for rtl/nvu/vrf.sv (vector register file)
# Depends on:  rtl/common/npe_pkg.sv, rtl/nvu/vrf.sv, cocotb, verilator
# Integration: run from testing/unit:   make TEST=vrf
# Tools:       cocotb + verilator
# =====================================================================
"""
Checks the 1R/1W vector register file: registered read (1-cycle latency),
synchronous write, and the read-before-write property the MPC sequencing relies
on (a read and write to the same address in one cycle returns the OLD value).

Data is VEC_W bits wide (128), which exceeds int64 — so values are compared as
raw unsigned ints, NOT through golden_compare (numpy int64 would overflow).
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


@cocotb.test()
async def test_vrf(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    VEC_W = len(dut.vec_r_data)              # 128
    NREGS = 2 ** len(dut.vec_r_addr)         # 2^ADDRWIDTH = 32
    model = [0] * NREGS

    dut.wen.value = 0
    dut.vec_r_addr.value = 0
    dut.vec_w_addr.value = 0
    await RisingEdge(dut.clk)

    rng = random.Random(0x71)

    # write a random wide pattern into every register
    for addr in range(NREGS):
        v = rng.getrandbits(VEC_W)           # random VEC_W-bit unsigned pattern
        dut.wen.value = 1
        dut.vec_w_addr.value = addr
        dut.vec_w_data.value = v
        await RisingEdge(dut.clk)            # synchronous write commits
        model[addr] = v
    dut.wen.value = 0

    # registered read: drive the address, take ONE clock, then sample
    for addr in range(NREGS):
        dut.vec_r_addr.value = addr
        await RisingEdge(dut.clk)
        await Timer(1, units="ns")
        got = int(dut.vec_r_data.value)
        assert got == model[addr], f"vrf read addr {addr}: mismatch"

    # read-before-write: read and write the same address in one cycle.
    # The RTL uses non-blocking writes, so the read must return the OLD value.
    A = 3
    newv = rng.getrandbits(VEC_W)
    dut.vec_r_addr.value = A
    dut.vec_w_addr.value = A
    dut.vec_w_data.value = newv
    dut.wen.value = 1
    await RisingEdge(dut.clk)
    await Timer(1, units="ns")
    assert int(dut.vec_r_data.value) == model[A], "read-before-write returned the NEW value"
    dut.wen.value = 0
    model[A] = newv

    # and the write did land: reading A again now returns the new value
    dut.vec_r_addr.value = A
    await RisingEdge(dut.clk)
    await Timer(1, units="ns")
    assert int(dut.vec_r_data.value) == model[A], "write did not commit"

    dut._log.info("vrf: %d x %d-bit regs, registered read + read-before-write OK", NREGS, VEC_W)
