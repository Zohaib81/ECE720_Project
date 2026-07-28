# =====================================================================
# File:        testing/integration/test_mmu_matmul.py
# Owner:       guneet.matharu
# Purpose:     L2 integration — full MATMULs streamed through the real
#              MIB -> MMU -> MMEM fabric, checked bit-exact against
#              sw/sim/mmu_model.py across all four flag combinations
# Depends on:  tb_mmu.sv (harness: mib + mmu_top + mmem), rtl/mmu/*, rtl/mem/*,
#              rtl/common/npe_pkg.sv, sw/sim/mmu_model.py, cocotb, verilator, numpy
# Integration: run from testing/integration:   make TEST=mmu
# Tools:       cocotb + verilator
# =====================================================================
"""
Loads matrices into the real MIB via its bus write port, issues a MATMUL to
mmu_top, lets the result stream through the PE array into the real MMEM, then
peeks it back out through MMEM's debug port and compares to mmu_model.matmul()
(exact integer Q8.8 matmul -> atol=0). Covers plain, bias, transpose+scale, and
ACC_EN K-tiling.

Requires N % NUM_PE == 0. NUM_PE is the npe_pkg sim sizing (NUM_PE_SIM, 16 as of
week 9; the paper's 128 makes the sim intractable) and is owned by the MMU/pkg
owners — N=16 below divides both 8 and 16, so the test survives that change.
BUS below is BUS_ELEMS, a separate parameter that is not tied to NUM_PE.
"""
import os
import sys

import cocotb
import numpy as np
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

# mmu_model golden lives in sw/sim (test runs from testing/integration)
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                "..", "..", "sw", "sim"))
import mmu_model  # noqa: E402

BUS = 8                                   # BUS_ELEMS: elements per MIB bus beat
FLG_BIAS, FLG_TRANS, FLG_SCALE, FLG_ACC = 1, 2, 4, 8   # flag masks (bits 0..3)


async def mib_load(dut, base, flat):
    """Stream a flat int16 list into MIB via the bus port, BUS elements per beat."""
    for off in range(0, len(flat), BUS):
        beat = flat[off:off + BUS]
        beat = list(beat) + [0] * (BUS - len(beat))     # zero-pad the last beat
        for i in range(BUS):
            dut.tb_wdata[i].value = int(beat[i])
        dut.tb_base.value = base + off
        dut.tb_we.value = 1
        await RisingEdge(dut.clk)
    dut.tb_we.value = 0


async def run_matmul(dut, a, b, dst, M, N, K, flags=0, imm=0):
    """Issue one MATMUL command and wait for the FSM to raise `done`."""
    dut.s0_addr.value = a
    dut.s1_addr.value = b
    dut.dst_addr.value = dst
    dut.dim_m.value = M
    dut.dim_n.value = N
    dut.dim_k.value = K
    dut.flags.value = flags
    dut.imm.value = imm
    dut.cmd_valid.value = 1
    await RisingEdge(dut.clk)
    dut.cmd_valid.value = 0
    for _ in range(200000):                 # generous cap so a hang fails cleanly
        await Timer(1, units="ns")
        if int(dut.done.value) == 1:
            return
        await RisingEdge(dut.clk)
    raise AssertionError("MATMUL never finished")


async def mmem_read(dut, base, count):
    """Peek `count` results out of MMEM via its debug read port."""
    out = []
    for i in range(count):
        dut.dbg_addr.value = base + i
        await Timer(1, units="ns")          # combinational debug read
        out.append(dut.dbg_data.value.signed_integer)
    return np.array(out, dtype=np.int64)


@cocotb.test()
async def test_mmu_matmul_vs_golden(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    # reset
    dut.rst_n.value = 0
    dut.tb_we.value = 0
    dut.cmd_valid.value = 0
    dut.dbg_addr.value = 0
    for i in range(BUS):
        dut.tb_wdata[i].value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    rng = np.random.RandomState(11)
    M, K, N = 4, 32, 16                     # K % 16 == 0, N % NUM_PE == 0 (8 or 16)

    A = rng.randint(-2000, 2000, (M, K)).astype(np.int64)
    B = rng.randint(-2000, 2000, (K, N)).astype(np.int64)
    BT = np.ascontiguousarray(B.T)          # B stored [N x K] for the transpose test
    BIAS = rng.randint(-2000, 2000, N).astype(np.int64)

    A_BASE, B_BASE, BT_BASE, BIAS_BASE, DST = 0x000, 0x400, 0x800, 0xC00, 0x10

    await mib_load(dut, A_BASE, A.flatten().tolist())
    await mib_load(dut, B_BASE, B.flatten().tolist())
    await mib_load(dut, BT_BASE, BT.flatten().tolist())
    await mib_load(dut, BIAS_BASE, BIAS.tolist())

    # 1) plain matmul
    await run_matmul(dut, A_BASE, B_BASE, DST, M, N, K)
    got = (await mmem_read(dut, DST, M * N)).reshape(M, N)
    exp = mmu_model.matmul(A, B)
    assert np.array_equal(got, exp), "plain matmul mismatch"
    dut._log.info("plain matmul: bit-exact")

    # 2) bias
    await run_matmul(dut, A_BASE, B_BASE, DST, M, N, K, FLG_BIAS, BIAS_BASE)
    got = (await mmem_read(dut, DST, M * N)).reshape(M, N)
    exp = mmu_model.matmul(A, B, bias_q=BIAS)
    assert np.array_equal(got, exp), "bias matmul mismatch"
    dut._log.info("bias matmul: bit-exact")

    # 3) transpose-B with scale (the QK^T / sqrt(dk) attention shape)
    await run_matmul(dut, A_BASE, BT_BASE, DST, M, N, K,
                     FLG_TRANS | FLG_SCALE, 3)
    got = (await mmem_read(dut, DST, M * N)).reshape(M, N)
    exp = mmu_model.matmul(A, BT, transpose_b=True, scale_shift=3)
    assert np.array_equal(got, exp), "transpose+scale matmul mismatch"
    dut._log.info("transpose+scale matmul: bit-exact")

    # 4) ACC_EN K-tiling: two half-K matmuls accumulate to the full result
    A1_BASE = 0x1000
    await mib_load(dut, A1_BASE, np.ascontiguousarray(A[:, :16]).flatten().tolist())
    await run_matmul(dut, A1_BASE, B_BASE, DST, M, N, 16)          # first 16 of K
    half = mmu_model.matmul(A[:, :16], B[:16])
    A2_BASE = 0x1400
    await mib_load(dut, A2_BASE, np.ascontiguousarray(A[:, 16:]).flatten().tolist())
    B2_BASE = 0x1800
    await mib_load(dut, B2_BASE, np.ascontiguousarray(B[16:]).flatten().tolist())
    await run_matmul(dut, A2_BASE, B2_BASE, DST, M, N, 16, FLG_ACC)
    got = (await mmem_read(dut, DST, M * N)).reshape(M, N)
    exp = mmu_model.matmul(A[:, 16:], B[16:], acc_init_q=half)
    assert np.array_equal(got, exp), "ACC_EN tiled matmul mismatch"
    dut._log.info("ACC_EN tiled matmul: bit-exact — MMU integration PASSES")
