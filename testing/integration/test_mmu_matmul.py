# =====================================================================
# File:        testing/integration/test_mmu_matmul.py
# Owner:       guneet.matharu
# Purpose:     integration test for the MMU matmul control + datapath
#              (rtl/mmu/mmu_top.sv) checked bit-exact vs sw/sim/mmu_model.py
# Depends on:  rtl/mmu/{mmu_top,mmu_pipeline,pe,mac,adder_tree}.sv,
#              rtl/common/npe_pkg.sv, sw/sim/mmu_model.py,
#              testing/common/golden_compare.py, cocotb, verilator, numpy
# Integration: run from testing/integration:   make TEST=mmu_matmul
# Tools:       cocotb + verilator
# =====================================================================
"""
The testbench impersonates the MIB/MMEM memories: mmu_top drives address/stride
outputs, we serve the matching matrix slices back on the *_data inputs, capture
the MMEM writes, and compare the assembled result to mmu_model.matmul() (exact
integer Q8.8 matmul -> atol=0). This first version covers the plain matmul
(flags=0); the header on mmu_top.sv asks for a bias/transpose/scale/acc sweep,
which extends this by loading bias/preload memories and setting the flag bits.

NOTE: build-ahead. Blocked until npe_pkg defines the MMU/mem constants
(MIB_AW, MMEM_AW, EXT_AW, BUS_ELEMS, LANES) and the FLG_* vs FLAG_*_EN names are
reconciled. Once it compiles, calibrate the MIB-server timing against dump.vcd.
"""
import os, sys, random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

# --- imports from sw/sim and testing/common (test runs from testing/integration) ---
_HERE = os.path.dirname(os.path.abspath(__file__))
_REPO = os.path.abspath(os.path.join(_HERE, "..", ".."))
sys.path.insert(0, os.path.join(_REPO, "sw", "sim"))
sys.path.insert(0, os.path.join(_REPO, "testing", "common"))
from mmu_model import matmul          # bit-exact golden
from golden_compare import compare     # shared grader

NUM_PE = 8            # MUST match -GNUM_PE in the Makefile
MACS   = 16           # MACS_PER_PE (chunk depth)
M, K, N = 4, 16, 8    # K % MACS == 0  and  N % NUM_PE == 0  (mmu_top constraints)

# --- build inputs and lay them out in a flat MIB memory (address -> int16) ---
rng = random.Random(0x11)
A = [[rng.randint(-128, 127) for _ in range(K)] for _ in range(M)]
B = [[rng.randint(-128, 127) for _ in range(N)] for _ in range(K)]

A0, B0 = 0, 0x1000
mib = {}
for r in range(M):
    for k in range(K):
        mib[A0 + r * K + k] = A[r][k]        # A row-major, stride K (mib_a_base)
for k in range(K):
    for n in range(N):
        mib[B0 + k * N + n] = B[k][n]         # B [K x N] row-major (non-transpose)


async def _serve_mib(dut, mib):
    """Model the MIB: each cycle, read the DUT's bases/strides and drive the slices."""
    while True:
        await RisingEdge(dut.clk)
        await Timer(1, units="ns")            # let combinational bases settle
        ab = int(dut.mib_a_base.value)
        for i in range(MACS):
            dut.mib_a_data[i].value = mib.get(ab + i, 0) & 0xFFFF
        gb = int(dut.mib_g_base.value)
        si = int(dut.mib_g_stride_i.value)
        sp = int(dut.mib_g_stride_p.value)
        for i in range(MACS):
            for p in range(NUM_PE):
                dut.mib_g_data[i][p].value = mib.get(gb + i * si + p * sp, 0) & 0xFFFF
        # unused in the plain matmul; held at 0 to avoid X (extend for bias/acc flags)
        for p in range(NUM_PE):
            dut.mib_bias_data[p].value = 0
            dut.mmem_acc_data[p].value = 0


async def _capture_mmem(dut, writes):
    """Record every MMEM write keyed by absolute address."""
    while True:
        await RisingEdge(dut.clk)
        await Timer(1, units="ns")
        if int(dut.mmem_we.value) == 1:
            base = int(dut.mmem_wbase.value)
            for p in range(NUM_PE):
                writes[base + p] = dut.mmem_wdata[p].value.signed_integer


@cocotb.test()
async def test_mmu_matmul(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    # reset
    dut.rst_n.value = 0
    dut.cmd_valid.value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    # start the memory-model coroutines before commanding
    cocotb.start_soon(_serve_mib(dut, mib))
    writes = {}
    cocotb.start_soon(_capture_mmem(dut, writes))

    # issue the MATMUL command (one beat; cmd_ready == IDLE)
    dut.s0_addr.value = A0; dut.s1_addr.value = B0; dut.dst_addr.value = 0
    dut.dim_m.value = M; dut.dim_n.value = N; dut.dim_k.value = K
    dut.flags.value = 0; dut.imm.value = 0
    dut.cmd_valid.value = 1
    await RisingEdge(dut.clk)
    dut.cmd_valid.value = 0

    # wait for the FSM to finish (done pulses one cycle in FIN)
    for _ in range(M * N * K + 100):
        await RisingEdge(dut.clk)
        if int(dut.done.value) == 1:
            break

    # assemble result from MMEM (dst_addr=0 -> element (r,c) at r*N + c) and grade
    got = [[writes.get(r * N + c, 0) for c in range(N)] for r in range(M)]
    exp = matmul(A, B).tolist()
    ok, worst = compare(got, exp, atol=0, name="mmu_matmul")
    assert ok, f"MMU matmul mismatch (worst {worst})"
    dut._log.info("mmu_matmul: %dx%dx%d matches golden bit-exact", M, K, N)
