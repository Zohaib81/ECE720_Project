# =====================================================================
# File:        testing/e2e/test_encoder.py
# Owner:       sean.hua
# Purpose:     end-to-end: run full encoder, compare vs golden
# Depends on:  compiler/encoder_program.py, rtl/top/npe_top.sv, verif/common/
# Integration: this is L10
# Tested by:   every intermediate == golden; cycles vs perf_model
# Tools:       cocotb, verilator
# =====================================================================

import json
import os
import sys

import cocotb
import numpy as np
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

REPO = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
sys.path.insert(0, os.path.join(REPO, "sw", "sim"))
BUILD = os.path.join(REPO, "sw", "compiler", "build")


async def ext_peek(dut, base, count):
    out = []
    for i in range(count):
        dut.ext_dbg_addr.value = base + i
        await Timer(1, units="ns")
        out.append(dut.ext_dbg_data.value.signed_integer)
    return np.array(out, dtype=np.int64)


@cocotb.test()
async def test_full_encoder(dut):
    manifest = json.load(open(os.path.join(BUILD, "manifest.json")))
    golden = np.load(os.path.join(BUILD, "golden.npz"))
    L = manifest["seq_len"]
    H = 768

    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    dut.rst_n.value = 0
    dut.start.value = 0
    dut.ext_dbg_addr.value = 0
    dut.mmem_dbg_addr.value = 0
    dut.nmem_dbg_addr.value = 0
    for _ in range(5):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    dut.start.value = 1
    await RisingEdge(dut.clk)
    dut.start.value = 0

    # run to HALT, with a generous cycle budget (predict_rtl_cycles ~2M @seq16)
    cycles = 0
    budget = 30_000_000
    while cycles < budget:
        await RisingEdge(dut.clk)
        cycles += 1
        if cycles % 250_000 == 0:
            dut._log.info(f"... {cycles:,} cycles, {int(dut.instr_count.value)} "
                          f"/ {manifest['instructions']} instructions retired")
        if int(dut.halted.value) == 1:
            break
    assert int(dut.halted.value) == 1, f"no HALT within {budget:,} cycles"
    dut._log.info(f"HALT after {cycles:,} cycles, "
                  f"{int(dut.instr_count.value)} instructions")

    # ---- bit-exact comparison of the result regions ----
    for name, region in (("X1", "X1_out"), ("X3", "X3_out")):
        base = manifest["ext"][region]["addr"]
        got = (await ext_peek(dut, base, L * H)).reshape(L, H)
        exp = golden[name]
        bad = np.argwhere(got != exp)
        if len(bad):
            r, c = bad[0]
            raise AssertionError(
                f"{name}: {len(bad)}/{L*H} mismatches, "
                f"first at [{r}, {c}] "
                f"rtl={got[r,c]} "
                f"gold={exp[r,c]}"
            )
        dut._log.info(f"{name}: {L}x{H} BIT-EXACT vs golden")

    # ---- cycle count vs the analytical model (report, not gate) ----
    sys.path.insert(0, os.path.join(REPO, "sw", "sim"))
    import perf_model
    pred = perf_model.predict_rtl_cycles(L)
    dut._log.info(f"cycles measured {cycles:,} vs perf-model predicted {pred:,} "
                  f"(ratio {cycles/pred:.2f}) — discuss in the report")
    dut._log.info("FULL BERT ENCODER END-TO-END: PASS")
