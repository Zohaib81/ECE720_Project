# =====================================================================
# File:        testing/e2e/test_encoder.py
# Owner:       sean.hua
# Purpose:     end-to-end encoder test with simulator-side HALT waiting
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
from cocotb.triggers import FallingEdge, RisingEdge, Timer, with_timeout
from cocotb.utils import get_sim_time

REPO = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
sys.path.insert(0, os.path.join(REPO, "sw", "sim"))
BUILD = os.path.join(REPO, "sw", "compiler", "build")

CLOCK_PERIOD_NS = 10
PROGRESS_PERIOD_CYCLES = 250_000


async def ext_peek(dut, base, count):
    out = []
    for i in range(count):
        dut.ext_dbg_addr.value = base + i
        await Timer(1, units="ns")
        out.append(dut.ext_dbg_data.value.signed_integer)
    return np.array(out, dtype=np.int64)


async def progress_monitor(dut, expected_instructions):
    """Report occasional progress without waking Python on every clock."""
    elapsed_cycles = 0

    while True:
        await Timer(
            PROGRESS_PERIOD_CYCLES * CLOCK_PERIOD_NS,
            units="ns",
        )
        elapsed_cycles += PROGRESS_PERIOD_CYCLES

        if int(dut.halted.value) == 1:
            return

        dut._log.info(
            f"... {elapsed_cycles:,} cycles, "
            f"{int(dut.instr_count.value)} / "
            f"{expected_instructions} instructions retired"
        )


@cocotb.test()
async def test_full_encoder(dut):
    with open(os.path.join(BUILD, "manifest.json"), encoding="utf-8") as fh:
        manifest = json.load(fh)

    # Copy the required arrays so the NPZ file can be closed immediately.
    with np.load(os.path.join(BUILD, "golden.npz")) as golden_npz:
        golden = {
            "X1": golden_npz["X1"].copy(),
            "X3": golden_npz["X3"].copy(),
        }

    L = manifest["seq_len"]
    H = 768

    # Clock is generated in tb_npe_top.sv.
    dut.rst_n.value = 0
    dut.start.value = 0
    dut.ext_dbg_addr.value = 0
    dut.mmem_dbg_addr.value = 0
    dut.nmem_dbg_addr.value = 0

    for _ in range(5):
        await RisingEdge(dut.clk)

    # Change control inputs on falling edges so they are stable before the
    # DUT's rising-edge sequential logic samples them. Deasserting `start`
    # immediately after RisingEdge can race Verilator's always_ff evaluation
    # and cause the ICU to miss the pulse completely.
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    await Timer(1, units="ns")
    assert int(dut.rst_n.value) == 1, (
        "Cocotb could not drive top-level rst_n high"
    )
    await RisingEdge(dut.clk)

    await FallingEdge(dut.clk)
    dut.start.value = 1
    await Timer(1, units="ns")
    assert int(dut.start.value) == 1, (
        "Cocotb could not drive top-level start high"
    )
    await RisingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.start.value = 0

    # The first instruction is a 12,288-element LOAD. At 8 elements/cycle it
    # should retire in roughly 1,540 cycles. Fail early with useful state if
    # the ICU is still at zero after a generous 5,000-cycle startup window.
    await Timer(5_000 * CLOCK_PERIOD_NS, units="ns")
    if int(dut.instr_count.value) == 0:
        debug_values = {}
        for name, path in {
            "rst_n": "rst_n",
            "start": "start",
            "halted": "halted",
            "icu_state": "u_dut.u_icu.st",
            "icu_pc": "u_dut.u_icu.pc",
            "mru_valid": "u_dut.mru_valid",
            "mru_ready": "u_dut.mru_ready",
            "mru_done": "u_dut.mru_done",
            "mru_state": "u_dut.u_mru.st",
            "mru_remaining": "u_dut.u_mru.remaining",
            "mru_count": "u_dut.mru_count",
        }.items():
            try:
                obj = dut
                for part in path.split("."):
                    obj = getattr(obj, part)
                debug_values[name] = int(obj.value)
            except Exception:
                debug_values[name] = "unavailable"

        raise AssertionError(
            "ICU retired 0 instructions after 5,000 cycles; "
            f"startup/debug state: {debug_values}"
        )

    dut._log.info(
        f"Startup OK: {int(dut.instr_count.value)} instruction(s) retired "
        "within the first 5,000 cycles"
    )

    # Wait for HALT inside the simulator instead of crossing into Python on
    # every cycle. The progress task wakes only once per 250,000 cycles.
    budget_cycles = 30_000_000
    start_ns = get_sim_time(units="ns")

    progress_task = cocotb.start_soon(
        progress_monitor(dut, manifest["instructions"])
    )

    try:
        await with_timeout(
            RisingEdge(dut.halted),
            budget_cycles * CLOCK_PERIOD_NS,
            "ns",
        )
    finally:
        progress_task.kill()

    end_ns = get_sim_time(units="ns")
    cycles = int((end_ns - start_ns) // CLOCK_PERIOD_NS)

    assert int(dut.halted.value) == 1, (
        f"no HALT within {budget_cycles:,} cycles"
    )

    dut._log.info(
        f"HALT after {cycles:,} cycles, "
        f"{int(dut.instr_count.value)} instructions"
    )

    # ---- bit-exact comparison of the result regions ----
    for name, region in (("X1", "X1_out"), ("X3", "X3_out")):
        base = manifest["ext"][region]["addr"]
        got = (await ext_peek(dut, base, L * H)).reshape(L, H)
        exp = golden[name]

        bad = np.argwhere(got != exp)
        if len(bad):
            r, c = bad[0]
            raise AssertionError(
                f"{name}: {len(bad)}/{L * H} mismatches, "
                f"first at [{r}, {c}] "
                f"rtl={got[r, c]} "
                f"gold={exp[r, c]}"
            )

        dut._log.info(f"{name}: {L}x{H} BIT-EXACT vs golden")

    # ---- cycle count vs analytical model (report only) ----
    import perf_model

    pred = perf_model.predict_rtl_cycles(L)
    dut._log.info(
        f"cycles measured {cycles:,} vs perf-model predicted {pred:,} "
        f"(ratio {cycles / pred:.2f}) — discuss in the report"
    )
    dut._log.info("FULL BERT ENCODER END-TO-END: PASS")
