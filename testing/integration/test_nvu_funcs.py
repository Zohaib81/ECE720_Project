# =====================================================================
# File:        testing/integration/test_nvu_funcs.py
# Owner:       guneet.matharu
# Purpose:     integration — every NVU function (COPY, GELU, VADD, SOFTMAX,
#              LAYERNORM, LAYERNORM+residual) executed by real microprograms
#              through MPC/VRF/VCU/SCU/LSU, checked bit-exact vs sw/sim/nvu_model.py
# Depends on:  tb_nvu.sv, rtl/nvu/* (incl. mpc, nvu_top), rtl/mem/*,
#              sw/compiler/build/nvu_prog.hex, sw/sim/tables/*.hex,
#              sw/sim/nvu_model.py, cocotb, verilator, numpy
# Integration: run from testing/integration:   make TEST=nvu
# Tools:       cocotb + verilator
# =====================================================================
"""
The harness plays the MMU (pokes MMEM) and MRU (pokes NMEM params/residuals),
issues an NVU command as the ICU would, waits for done, then peeks results from
NMEM / MIB and compares to nvu_model.py (bit-exact, atol=0).

Week-6 done target is GELU + VADD green; SOFTMAX / LAYERNORM are expected to
shake out real mpc/nvu_top bugs — file those to Zobe with the op + got/exp.
"""
import os
import sys

import cocotb
import numpy as np
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                "..", "..", "sw", "sim"))
import nvu_model  # noqa: E402

OP_GELU, OP_SOFTMAX, OP_LAYERNORM, OP_VADD, OP_COPY = 0x20, 0x21, 0x22, 0x23, 0x24
MEM_EXT, MEM_MIB, MEM_MMEM, MEM_NMEM = 0, 1, 2, 3
FLG_RESIDUAL = 1 << 4


async def poke(dut, port, base, mat):
    """Preload a memory through its testbench write port, one full beat per cycle.

    Beat width is read from the DUT, never hardcoded. These ports are sized by
    npe_pkg (MMEM by NUM_PE, NMEM by LANES) and those move with the simulation
    sizing — NUM_PE went 8 -> 16 in week 9. Stepping by the true port width also
    drives every lane on every beat; an earlier version stepped by 8 into a
    wider port and only produced correct memory because each beat's undriven
    tail happened to be overwritten by the next one.
    """
    data = getattr(dut, f"{port}_poke_data")
    w = len(data)
    flat = np.asarray(mat).flatten().tolist()
    for off in range(0, len(flat), w):
        beat = list(flat[off:off + w])
        beat += [0] * (w - len(beat))                 # zero-pad the last beat
        for i in range(w):
            data[i].value = int(beat[i])
        getattr(dut, f"{port}_poke_base").value = base + off
        getattr(dut, f"{port}_poke_we").value = 1
        await RisingEdge(dut.clk)
    getattr(dut, f"{port}_poke_we").value = 0


async def mmem_poke(dut, base, mat):
    await poke(dut, "mmem", base, mat)


async def nmem_poke(dut, base, mat):
    await poke(dut, "nmem", base, mat)


async def run_op(dut, op, dst_mem, dst, s0_mem, s0, M, N,
                 s1_mem=0, s1=0, flags=0, imm=0, timeout=400000):
    """Issue one NVU command and wait for the microprogram to raise done."""
    dut.op.value = op
    dut.flags.value = flags
    dut.dst_mem.value = dst_mem
    dut.dst_addr.value = dst
    dut.s0_mem.value = s0_mem
    dut.s0_addr.value = s0
    dut.s1_mem.value = s1_mem
    dut.s1_addr.value = s1
    dut.dim_m.value = M
    dut.dim_n.value = N
    dut.imm.value = imm
    dut.cmd_valid.value = 1
    await RisingEdge(dut.clk)
    dut.cmd_valid.value = 0
    for _ in range(timeout):
        await Timer(1, units="ns")
        if int(dut.done.value) == 1:
            return
        await RisingEdge(dut.clk)

    raise AssertionError(f"op {op:#x} never finished")


async def peek(dut, which, base, count):
    """Read `count` elements out of NMEM or MIB via their debug ports."""
    out = []
    for i in range(count):
        if which == "nmem":
            dut.nmem_dbg_addr.value = base + i
        else:
            dut.mib_dbg_addr.value = base + i
        await Timer(1, units="ns")
        v = (dut.nmem_dbg_data if which == "nmem" else dut.mib_dbg_data)
        out.append(v.value.signed_integer)
    return np.array(out, dtype=np.int64)


@cocotb.test()
async def test_nvu_all_functions(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    dut.rst_n.value = 0
    for sig in ("cmd_valid", "mmem_poke_we", "nmem_poke_we"):
        getattr(dut, sig).value = 0
    dut.nmem_dbg_addr.value = 0
    dut.mib_dbg_addr.value = 0
    # widths come from the DUT (npe_pkg sizing), so nothing is left undriven
    NUM_PE = len(dut.mmem_poke_data)
    LANES = len(dut.nmem_poke_data)
    for i in range(NUM_PE):
        dut.mmem_poke_data[i].value = 0
    for i in range(LANES):
        dut.nmem_poke_data[i].value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)
    dut._log.info("tb_nvu sizing: NUM_PE=%d, LANES=%d", NUM_PE, LANES)

    rng = np.random.RandomState(21)
    M, N = 4, 32                                   # N % LANES == 0

    X = rng.randint(-1024, 1024, (M, N)).astype(np.int64)
    await mmem_poke(dut, 0x100, X)

    # ---- COPY: MMEM -> MIB, lossless ----
    await run_op(dut, OP_COPY, MEM_MIB, 0x40, MEM_MMEM, 0x100, M, N)
    got = (await peek(dut, "mib", 0x40, M * N)).reshape(M, N)
    assert np.array_equal(got, X), "COPY not lossless"
    dut._log.info("COPY: bit-exact")

    # ---- GELU: MMEM -> NMEM ----
    await run_op(dut, OP_GELU, MEM_NMEM, 0x200, MEM_MMEM, 0x100, M, N)
    got = (await peek(dut, "nmem", 0x200, M * N)).reshape(M, N)
    exp = nvu_model.gelu(X)
    assert np.array_equal(got, exp), (
        f"GELU mismatch\n  in  [0,:8]={X[0, :8]}\n  got [0,:8]={got[0, :8]}"
        f"\n  exp [0,:8]={exp[0, :8]}\n  matching elems: {int((got == exp).sum())}/{got.size}")
    dut._log.info("GELU: bit-exact vs golden")

    # ---- VADD: MMEM + NMEM -> NMEM (saturating) ----
    Y = rng.randint(-1024, 1024, (M, N)).astype(np.int64)
    await nmem_poke(dut, 0x300, Y)
    await run_op(dut, OP_VADD, MEM_NMEM, 0x400, MEM_MMEM, 0x100, M, N,
                 s1_mem=MEM_NMEM, s1=0x300)
    got = (await peek(dut, "nmem", 0x400, M * N)).reshape(M, N)
    exp = nvu_model.vadd(X, Y)
    assert np.array_equal(got, exp), "VADD mismatch"
    dut._log.info("VADD: bit-exact vs golden")

    # ---- SOFTMAX: MMEM -> MIB (attention-shaped values) ----
    S = rng.randint(-2048, 2048, (M, N)).astype(np.int64)
    await mmem_poke(dut, 0x600, S)
    # SRC1 = NMEM scratch tile for the exp staging pass (see softmax.mprog)
    await run_op(dut, OP_SOFTMAX, MEM_MIB, 0x800, MEM_MMEM, 0x600, M, N,
                 s1_mem=MEM_NMEM, s1=0x4000)
    got = (await peek(dut, "mib", 0x800, M * N)).reshape(M, N)
    exp = nvu_model.softmax(S)
    assert np.array_equal(got, exp), \
        f"SOFTMAX mismatch:\n{got}\nvs\n{exp}"
    dut._log.info("SOFTMAX: bit-exact vs golden (3-pass microprogram + SDIV)")

    # ---- LAYERNORM: MMEM -> NMEM, params in NMEM ----
    G = rng.randint(200, 320, N).astype(np.int64)        # gamma ~ 1.0 Q8.8
    Bt = rng.randint(-64, 64, N).astype(np.int64)        # beta small
    PARAM = 0x900
    await nmem_poke(dut, PARAM, G)
    await nmem_poke(dut, PARAM + N, Bt)
    L = rng.randint(-512, 512, (M, N)).astype(np.int64)
    await mmem_poke(dut, 0xA00, L)
    await run_op(dut, OP_LAYERNORM, MEM_NMEM, 0xB00, MEM_MMEM, 0xA00, M, N,
                 imm=PARAM)
    got = (await peek(dut, "nmem", 0xB00, M * N)).reshape(M, N)
    exp = nvu_model.layernorm(L, G, Bt)
    assert np.array_equal(got, exp), \
        f"LAYERNORM mismatch:\n{got}\nvs\n{exp}"
    dut._log.info("LAYERNORM: bit-exact vs golden (SDIV prologue + rsqrt PWL)")

    # ---- LAYERNORM + fused residual ----
    Rres = rng.randint(-512, 512, (M, N)).astype(np.int64)
    await nmem_poke(dut, 0xC00, Rres)
    await run_op(dut, OP_LAYERNORM, MEM_NMEM, 0xD00, MEM_MMEM, 0xA00, M, N,
                 s1_mem=MEM_NMEM, s1=0xC00, flags=FLG_RESIDUAL, imm=PARAM)
    got = (await peek(dut, "nmem", 0xD00, M * N)).reshape(M, N)
    exp = nvu_model.layernorm(L, G, Bt, residual_q=Rres)
    assert np.array_equal(got, exp), "LAYERNORM+residual mismatch"
    dut._log.info("LAYERNORM+residual: bit-exact — ALL NVU FUNCTIONS PASS")
