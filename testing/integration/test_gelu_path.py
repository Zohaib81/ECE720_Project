
# =====================================================================
# File:        testing/integration/test_gelu_path.py
# Owner:       guneet.matharu
# Purpose:     integration test for the GELU path through rtl/nvu/pwl_unit.sv,
#              checked against the bit-exact software golden (sw/sim/pwl_fixed.py)
# Depends on:  tb_pwl_unit.sv, rtl/nvu/pwl_unit.sv, sw/sim/pwl_fixed.py,
#              testing/common/golden_compare.py, cocotb, verilator, numpy
# Integration: run from testing/integration:   make TEST=gelu
# Tools:       cocotb + verilator
# =====================================================================
"""
Sweeps Q8.8 inputs through the PWL unit configured for GELU and checks each
registered output against eval_fixed() from sw/sim/pwl_fixed.py. pwl_fixed IS the
spec for pwl_unit (same clamp -> priority-encode -> dx*slope>>8 + kv -> sat16), so
this is a bit-exact check (atol=0) of RTL vs the software model.
"""
import os, sys
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

## path setup
_HERE = os.path.dirname(os.path.abspath(__file__))
_REPO = os.path.abspath(os.path.join(_HERE, "..", ".."))
sys.path.insert(0, os.path.join(_REPO, "sw", "sim"))
sys.path.insert(0, os.path.join(_REPO, "testing", "common"))
from pwl_fixed import hexfile_to_table, eval_fixed
from golden_compare import compare

# nlin_fns_e: GELU = 0, EXP = 1, RSQRT = 2
PWL_GELU = 0
_TABLE = hexfile_to_table(os.path.join(_REPO, "sw", "sim", "tables", "gelu.hex"))

@cocotb.test()
async def test_gelu_path(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    dut.rst_n.value = 0
    dut.x_valid.value = 0
    dut.y_ready.value = 1
    dut.fn_sel.value = PWL_GELU
    dut.x_data.value = 0
    for _ in range(3): await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    xs = list(range(-4*256, 4*256 + 1, 16))
    worst = 0
    for x in xs:
        dut.x_data.value = x & 0xFFFF
        dut.x_valid.value = 1
        await RisingEdge(dut.clk)
        await Timer(1, units="ns")
        assert int(dut.y_valid.value) == 1, f"x={x}: out not asserted"
        got = dut.y_data.value.signed_integer
        exp = int(eval_fixed(x, _TABLE))
        ok, w = compare(got, exp, atol=0, name=f"gelu x={x}")
        worst = max(worst, w)
        assert ok, (f"GELU mismatch x={x} ({x/256:.3f}): "
                    f"got {got} ({got/256:.3f}), exp {exp} ({exp/256:.3f})")

    dut._log.info("gelu_path: %d pts bit-exact (worst %d LSB)", len(xs), worst)

