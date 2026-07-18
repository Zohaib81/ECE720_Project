# =====================================================================
# File:        testing/unit/test_pwl_unit.py
# Owner:       guneet.matharu
# Purpose:     cocotb unit test for rtl/nvu/pwl_unit.sv — bit-exact vs the
#              software golden across all three PWL tables
# Depends on:  tb_pwl.sv, rtl/nvu/pwl_unit.sv, rtl/common/{npe_pkg,handshake_if}.sv,
#              sw/sim/pwl_fixed.py, cocotb, verilator, numpy
# Integration: run from testing/unit:   make TEST=pwl
# Tools:       cocotb + verilator
# =====================================================================
"""
Sweeps Q8.8 inputs through the PWL unit for GELU, EXP and RSQRT and checks each
registered output against eval_fixed() from sw/sim/pwl_fixed.py.

pwl_fixed IS the spec for pwl_unit (same clamp -> priority-encode -> dx*slope>>8
+ kv -> sat16) and both read the same frozen .hex tables, so this is a bit-exact
check (atol=0).

The sweep range is DERIVED PER TABLE from that table's own knots, not fixed.
An earlier version swept a hardcoded -4.0..+4.0 for all three functions, which
silently skipped the top segments of gelu (top knot +8.0) and rsqrt: the tables
implement their upper clamp as a final zero-slope segment, so never selecting
that segment means never testing the clamp. exp (top knot 0.0) was the only
table whose domain fell inside the old window, which is why it was the only one
reporting the segment-selection defect that all three share.

Each table is therefore swept from below kx[0] to above kx[nseg], with every
knot and its +/-1 neighbours hit exactly, plus the Q8.8 extremes.
"""
import os
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

# --- cross-tree imports (test runs from testing/unit/) ---
_HERE = os.path.dirname(os.path.abspath(__file__))
_REPO = os.path.abspath(os.path.join(_HERE, "..", ".."))
sys.path.insert(0, os.path.join(_REPO, "sw", "sim"))

from pwl_fixed import hexfile_to_table, eval_fixed   # noqa: E402

# (fn_sel encoding in npe_pkg.nlin_fns_e, matching table file)
FUNCS = [(0, "gelu.hex"), (1, "exp.hex"), (2, "rsqrt.hex")]

Q88_MIN, Q88_MAX = -32768, 32767
DENSE_POINTS = 400          # interior samples per table; sim cost is negligible


def sweep_points(table):
    """Q8.8 codes to drive for one table, derived from that table's knots.

    Covers the full domain plus a margin either side, and lands exactly on every
    knot and its immediate neighbours so each segment boundary -- including the
    final zero-slope clamp segment at kx[nseg] -- is actually selected.
    """
    nseg = int(table["nseg"])
    lo, hi = int(table["kx"][0]), int(table["kx"][nseg])

    margin = max(256, (hi - lo) // 4)               # >= 1.0 of out-of-domain either side
    start, stop = lo - margin, hi + margin
    step = max(1, (stop - start) // DENSE_POINTS)

    xs = set(range(start, stop + 1, step))
    for i in range(nseg + 1):                       # nseg+1 knots, not nseg
        k = int(table["kx"][i])
        xs.update((k - 1, k, k + 1))
    xs.update((Q88_MIN, Q88_MIN + 1, Q88_MAX - 1, Q88_MAX))

    return sorted(x for x in xs if Q88_MIN <= x <= Q88_MAX)


def segment_of(x, table):
    """Segment the golden selects for x -- reported on failure so a mismatch
    points straight at the selection logic rather than at the arithmetic."""
    nseg, kx = int(table["nseg"]), table["kx"]
    for i in range(nseg, -1, -1):
        if x >= int(kx[i]):
            return i
    return 0


@cocotb.test()
async def test_pwl_unit(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    # reset (async active-low); test is always ready to accept outputs, which
    # makes x_ready follow y_ready = 1 so every input is accepted
    dut.rst_n.value = 0
    dut.x_valid.value = 0
    dut.y_ready.value = 1
    dut.x_data.value = 0
    dut.fn_sel.value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    for fn_sel, tbl in FUNCS:
        table = hexfile_to_table(os.path.join(_REPO, "sw", "sim", "tables", tbl))
        dut.fn_sel.value = fn_sel

        xs = sweep_points(table)
        nseg = int(table["nseg"])
        dut._log.info("pwl %s: nseg=%d, domain [%d, %d], sweeping %d points",
                      tbl, nseg, int(table["kx"][0]), int(table["kx"][nseg]), len(xs))

        for x in xs:
            dut.x_data.value = x & 0xFFFF
            dut.x_valid.value = 1
            await RisingEdge(dut.clk)                # pwl registers f(x)
            await Timer(1, units="ns")
            assert int(dut.y_valid.value) == 1, f"{tbl} x={x}: out valid not asserted"
            got = dut.y_data.value.signed_integer
            exp = int(eval_fixed(x, table))
            seg = segment_of(x, table)
            assert got == exp, (
                f"{tbl} x={x} ({x / 256:.3f}): "
                f"got {got} ({got / 256:.3f}), exp {exp} ({exp / 256:.3f})\n"
                f"  golden selects segment {seg} of {nseg}: "
                f"kx={int(table['kx'][seg])} kv={int(table['kv'][seg])} "
                f"slope={int(table['slope'][seg])}")

        dut._log.info("pwl %s: bit-exact vs pwl_fixed golden over %d points "
                      "(all %d segments incl. clamp)", tbl, len(xs), nseg)
