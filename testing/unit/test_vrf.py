# =====================================================================
# File:        testing/unit/test_vrf.py
# Owner:       guneet.matharu
# Purpose:     cocotb unit test for rtl/nvu/vrf.sv (vector register file)
# Depends on:  rtl/common/npe_pkg.sv, rtl/nvu/vrf.sv, cocotb, verilator
# Integration: run from testing/unit:   make TEST=vrf
# Tools:       cocotb + verilator
# =====================================================================
"""
Checks the multi-port vector register file: NUM_VREGS x VRWIDTH with 8 logical
read ports (LSU + three VCU slots) and 4 logical write ports.

  - reads are COMBINATIONAL (continuous assigns), so they are sampled after a
    settle Timer with no clock edge — same-cycle VLIW operand selection
  - writes are synchronous; all 4 ports are exercised by rotating across them
  - write-port priority: if two ports target the same register in one cycle the
    numerically higher port wins (wen3 > wen2 > wen1 > wen0)

Data is VRWIDTH bits wide (512), which far exceeds int64 — so values are
compared as raw unsigned ints, NOT through golden_compare (numpy would overflow).
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


@cocotb.test()
async def test_vrf(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    #512
    VRWIDTH = len(dut.rdata0)
    #32
    NUM_VREGS = 2 ** len(dut.raddr0)
    model = [0] * NUM_VREGS

    #derive sizes from dut, loops over the numbered ports instead of writing them out 8 times
    for p in range(4):
        getattr(dut, f"wen{p}").value = 0
    for p in range(8):
        getattr(dut, f"raddr{p}").value = 0
    await RisingEdge(dut.clk)

    rng = random.Random(0x71)
    #fill every register, rotating across the 4 write ports to exercise all of them
    for addr in range(NUM_VREGS):
        v = rng.getrandbits(VRWIDTH)
        p = addr % 4
        getattr(dut, f"wen{p}").value = 1
        getattr(dut, f"waddr{p}").value = addr
        getattr(dut, f"wdata{p}").value = v
        await RisingEdge(dut.clk)
        getattr(dut, f"wen{p}").value = 0
        model[addr] = v

    #combinational reads: 8 different addresses at once
    for base in range(0, NUM_VREGS, 8):
        addrs = [(base+ i) % NUM_VREGS for i in range(8)]
        for p in range(8):
            getattr(dut, f"raddr{p}").value = addrs[p]
        await Timer(1, units="ns")
        for p in range(8):
            got = int(getattr(dut, f"rdata{p}").value)
            assert got == model[addrs[p]],f"read port {p}, addr {addrs[p]}: mismatch"
    #write port priority, tow ports hit the same register, higher port must win
    A = 5
    lo, hi = rng.getrandbits(VRWIDTH), rng.getrandbits(VRWIDTH)
    dut.wen1.value = 1
    dut.waddr1.value = A
    dut.wdata1.value = lo
    dut.wen3.value= 1
    dut.waddr3.value = A
    dut.wdata3.value = hi
    await RisingEdge(dut.clk)
    dut.wen1.value = 0
    dut.wen3.value = 0
    dut.raddr0.value = A
    await Timer(1, units="ns")
    assert int(dut.rdata0.value) == hi, "write priority: wen3 should beat wen1"
    model[A] = hi

