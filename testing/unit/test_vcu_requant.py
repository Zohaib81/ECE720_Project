# =====================================================================
# File:        testing/unit/test_vcu_requant.py
# Owner:       guneet.matharu
# Purpose:     cocotb unit test for the VMUL requantize stage in rtl/nvu/vcu.sv
#              — asserts the round-half-up convention on the >>imm shift
# Depends on:  tb_vcu.sv, rtl/nvu/vcu.sv (+ its functional units),
#              rtl/common/{npe_pkg,handshake_if}.sv, cocotb, verilator
# Integration: run from testing/unit:   make TEST=requant
# Tools:       cocotb + verilator
# =====================================================================
"""
vcu_mult produces a full-width product; vcu.sv then requantizes it with
`>>> imm` and saturates. test_vcu_mult covers the product only — it never
exercises that shift, which is how a rounding-convention defect reached the
softmax integration test before anything at unit level complained.

The convention is fixed by the software golden (sw/sim/nvu_model.py::_rq,
"round-half-up arithmetic shift (the hardware requantize convention)"):

    rq(x, sh) = (x + (1 << (sh-1))) >> sh

A plain arithmetic shift floors instead, which is <= the rounded value and
never above — a systematic 1-LSB downward bias that only appears when the
discarded bits are at or past the half point. Every vector below is chosen so
the two conventions DISAGREE, so a truncating implementation cannot pass by
accident; the `exact` cases pin the boundary from the other side by sitting one
LSB below half, where both conventions must agree.

Both requantize paths in vcu.sv are covered: src1_is_scalar=1 (VSMUL, what
softmax uses) and src1_is_scalar=0 (VVMUL, what layernorm's square step uses).
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

LANES = 8      # MUST match COMPILE_ARGS -GLANES in the Makefile
W = 16         # MUST match COMPILE_ARGS -GW
VCU_VMUL = 0x6

INT16_MIN, INT16_MAX = -(1 << (W - 1)), (1 << (W - 1)) - 1


def rq(x, sh):
    """Round-half-up arithmetic shift — mirrors nvu_model._rq (the spec)."""
    return x if sh == 0 else (x + (1 << (sh - 1))) >> sh


def truncating(x, sh):
    """Plain arithmetic shift (floor) — what a missing rounding term produces.
    Only used to label failures, never as the expected value."""
    return x >> sh


def sat16(v):
    return max(INT16_MIN, min(INT16_MAX, v))


async def do_vmul(dut, a_vec, b_vec, scalar, sh, src1_scalar):
    """Issue one VMUL beat and return the registered lane outputs.

    vcu registers its operands on the accepting edge and presents vd_data the
    following delta, so results are read one edge after in_valid is asserted.
    """
    for i in range(LANES):
        dut.vs0_data[i].value = a_vec[i]
        dut.vs1_data[i].value = b_vec[i]
    dut.scalar1_data.value = scalar
    dut.imm.value = sh
    dut.src1_is_scalar.value = 1 if src1_scalar else 0
    dut.vcu_op.value = VCU_VMUL
    dut.in_valid.value = 1

    await RisingEdge(dut.clk)
    await Timer(1, units="ns")
    got = [dut.vd_data[i].value.signed_integer for i in range(LANES)]
    valid = int(dut.vd_valid.value)

    dut.in_valid.value = 0
    await RisingEdge(dut.clk)
    return got, valid


def check(dut, got, products, sh, label):
    """Compare against round-half-up, naming the convention on mismatch."""
    for i, prod in enumerate(products):
        exp = sat16(rq(prod, sh))
        alt = sat16(truncating(prod, sh))
        if got[i] == exp:
            continue
        hint = ("  -> matches TRUNCATION, not round-half-up: the requantize is "
                "missing its +(1<<(sh-1)) rounding term"
                if got[i] == alt and alt != exp else
                "  -> matches neither convention; check saturation / operand path")
        raise AssertionError(
            f"{label} lane {i}: product={prod} >> {sh}\n"
            f"  got {got[i]}, expected {exp} (round-half-up), "
            f"truncating would give {alt}\n{hint}")


@cocotb.test()
async def test_vcu_requant(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    dut.rst_n.value = 0
    dut.in_valid.value = 0
    dut.vcu_op.value = 0
    dut.imm.value = 0
    dut.src0_is_scalar.value = 0
    dut.src1_is_scalar.value = 0
    dut.dst_is_scalar.value = 0
    dut.lane_mask.value = (1 << LANES) - 1        # all lanes enabled
    dut.scalar0_data.value = 0
    dut.scalar1_data.value = 0
    for i in range(LANES):
        dut.vs0_data[i].value = 0
        dut.vs1_data[i].value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    # ---- directed: exact half-way products, where the conventions diverge ----
    # (a, scalar, sh, note). sh=15 is softmax's VSMUL; sh=8 is the Q8.8 requantize.
    HALFWAY = [
        (1, 1 << 14, 15, "exact half, positive"),
        (-1, 1 << 14, 15, "exact half, negative"),
        (3, 128, 8, "exact half, positive"),
        (-3, 128, 8, "exact half, negative"),
        (5, (1 << 14) + (1 << 13), 15, "above half, positive"),
        # Negating an above-half product does NOT stay above half: both shifts
        # floor, so what matters is the fraction ABOVE the floor. 5*24576 >> 15
        # is 3.75 (fraction .75, discriminates) but -5*24576 is -3.75, whose
        # fraction above floor(-4) is .25 — both conventions then give -4.
        # -3*24576 = -2.25 keeps the fraction at .75 where they diverge.
        (-3, (1 << 14) + (1 << 13), 15, "above half, negative"),
    ]
    for a, scalar, sh, note in HALFWAY:
        prod = a * scalar
        assert rq(prod, sh) != truncating(prod, sh), \
            f"bad vector: {note} does not discriminate the two conventions"
        got, valid = await do_vmul(dut, [a] * LANES, [0] * LANES, scalar, sh, True)
        assert valid == 1, f"vd_valid not asserted for {note}"
        check(dut, got, [prod] * LANES, sh, f"VSMUL {note}")
    dut._log.info("vcu requantize: %d half-way cases round half up (VSMUL)", len(HALFWAY))

    # ---- directed: one LSB below half — both conventions must agree here ----
    for a, scalar, sh in [(1, (1 << 14) - 1, 15), (-1, (1 << 14) - 1, 15), (1, 127, 8)]:
        prod = a * scalar
        got, _ = await do_vmul(dut, [a] * LANES, [0] * LANES, scalar, sh, True)
        check(dut, got, [prod] * LANES, sh, "VSMUL just-below-half")
    dut._log.info("vcu requantize: below-half cases unchanged (no over-rounding)")

    # ---- randomised sweep, both requantize paths ----
    rng = random.Random(0x5EED)
    for _ in range(24):
        sh = rng.choice([0, 1, 8, 12, 15, 16])
        # vector x scalar (VSMUL): softmax's normalisation step
        A = [rng.randint(INT16_MIN, INT16_MAX) for _ in range(LANES)]
        scalar = rng.randint(-(1 << 20), 1 << 20)
        got, _ = await do_vmul(dut, A, [0] * LANES, scalar, sh, True)
        check(dut, got, [a * scalar for a in A], sh, f"VSMUL random sh={sh}")

        # vector x vector (VVMUL): layernorm's squaring step
        B = [rng.randint(INT16_MIN, INT16_MAX) for _ in range(LANES)]
        got, _ = await do_vmul(dut, A, B, 0, sh, False)
        check(dut, got, [a * b for a, b in zip(A, B)], sh, f"VVMUL random sh={sh}")
    dut._log.info("vcu requantize: 24 random beats x 2 paths match round-half-up "
                  "(incl. saturation)")
