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
check (atol=0). One sweep range works for all three functions because the RTL and
the golden both clamp out-of-domain inputs to the end knots.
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

        for x in range(-4 * 256, 4 * 256 + 1, 16):   # Q8.8 codes, -4.0 .. +4.0
            dut.x_data.value = x & 0xFFFF
            dut.x_valid.value = 1
            await RisingEdge(dut.clk)                # pwl registers f(x)
            await Timer(1, units="ns")
            assert int(dut.y_valid.value) == 1, f"{tbl} x={x}: out valid not asserted"
            got = dut.y_data.value.signed_integer
            exp = int(eval_fixed(x, table))
            assert got == exp, (f"{tbl} x={x} ({x / 256:.3f}): "
                                f"got {got} ({got / 256:.3f}), exp {exp} ({exp / 256:.3f})")

        dut._log.info("pwl %s: bit-exact vs pwl_fixed golden", tbl)
