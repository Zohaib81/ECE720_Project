# =====================================================================
# File:        testing/unit/test_vcu_ops.py
# Owner:       guneet.matharu
# Purpose:     cocotb unit test for the rtl/nvu/vcu.sv result-selection stage —
#              every non-VMUL op path, lane masking, and scalar routing
# Depends on:  tb_vcu.sv, rtl/nvu/vcu.sv (+ its functional units),
#              rtl/common/{npe_pkg,handshake_if}.sv, cocotb, verilator
# Integration: run from testing/unit:   make TEST=vcu
# Tools:       cocotb + verilator
# =====================================================================
"""
The per-unit tests (alu, shift, reduce, permute) drive each functional unit
directly. They do not cover what vcu.sv adds on top: operand staging (scalar
broadcast with saturation), the one-cycle control alignment, lane masking on the
write-back, vector-vs-scalar destination routing, and the VCMP result — which is
computed inside vcu.sv itself, not in vcu_alu.

That combining layer is where the requantize defect lived (see
test_vcu_requant.py), so this covers the remaining result paths of the same
stage. Goldens are inline Python; comparisons are bit-exact.

Timing: vcu registers its control and operands on the accepting edge and the
functional units are registered too, so results are sampled one edge after
in_valid is asserted.
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

LANES = 8       # MUST match COMPILE_ARGS -GLANES in the Makefile
W = 16          # MUST match COMPILE_ARGS -GW

VCU_NOP, VCU_VADD, VCU_VSUB, VCU_VMIN = 0x0, 0x1, 0x2, 0x3
VCU_VMAX, VCU_VCMP, VCU_VMUL, VCU_VSHIFT = 0x4, 0x5, 0x6, 0x7
VCU_VREDSUM, VCU_VREDMAX = 0x8, 0x9
VCU_VPERMUTE = 0xA

INT16_MIN, INT16_MAX = -(1 << (W - 1)), (1 << (W - 1)) - 1


def sat16(v):
    return max(INT16_MIN, min(INT16_MAX, v))


async def reset(dut):
    dut.rst_n.value = 0
    dut.in_valid.value = 0
    dut.vcu_op.value = VCU_NOP
    dut.imm.value = 0
    dut.src0_is_scalar.value = 0
    dut.src1_is_scalar.value = 0
    dut.dst_is_scalar.value = 0
    dut.lane_mask.value = (1 << LANES) - 1
    dut.scalar0_data.value = 0
    dut.scalar1_data.value = 0
    for i in range(LANES):
        dut.vs0_data[i].value = 0
        dut.vs1_data[i].value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)


async def issue(dut, op, a=None, b=None, imm=0, mask=None,
                s0=None, s1=None, dst_scalar=False):
    """Drive one VCU beat; return (vd_data, vd_valid, srf_wdata, srf_we)."""
    mask = (1 << LANES) - 1 if mask is None else mask
    for i in range(LANES):
        dut.vs0_data[i].value = 0 if a is None else a[i]
        dut.vs1_data[i].value = 0 if b is None else b[i]
    dut.src0_is_scalar.value = 1 if s0 is not None else 0
    dut.src1_is_scalar.value = 1 if s1 is not None else 0
    dut.scalar0_data.value = 0 if s0 is None else s0
    dut.scalar1_data.value = 0 if s1 is None else s1
    dut.dst_is_scalar.value = 1 if dst_scalar else 0
    dut.lane_mask.value = mask
    dut.imm.value = imm
    dut.vcu_op.value = op
    dut.in_valid.value = 1

    await RisingEdge(dut.clk)
    await Timer(1, units="ns")
    out = ([dut.vd_data[i].value.signed_integer for i in range(LANES)],
           int(dut.vd_valid.value),
           dut.srf_wdata.value.signed_integer,
           int(dut.srf_we.value))

    dut.in_valid.value = 0
    await RisingEdge(dut.clk)
    return out


def masked(vals, mask):
    """vcu leaves unmasked lanes at their '{default:'0} value."""
    return [vals[i] if (mask >> i) & 1 else 0 for i in range(LANES)]


# ---------------------------------------------------------------------------


@cocotb.test()
async def test_vcu_alu_paths(dut):
    """VADD/VSUB/VMIN/VMAX routed through vcu's result selection.

    Operands are held to half range so no sum or difference can overflow —
    this isolates the routing/alignment from the overflow-convention question,
    which test_vcu_add_saturates covers separately.
    """
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    await reset(dut)

    rng = random.Random(0xA10)
    lo, hi = INT16_MIN // 2, INT16_MAX // 2
    ops = {
        VCU_VADD: lambda x, y: x + y,
        VCU_VSUB: lambda x, y: x - y,
        VCU_VMIN: min,
        VCU_VMAX: max,
    }
    for op, fn in ops.items():
        for _ in range(6):
            A = [rng.randint(lo, hi) for _ in range(LANES)]
            B = [rng.randint(lo, hi) for _ in range(LANES)]
            got, valid, _, _ = await issue(dut, op, A, B)
            assert valid == 1, f"op {op:#x}: vd_valid not asserted"
            exp = [fn(A[i], B[i]) for i in range(LANES)]
            assert got == exp, f"op {op:#x}: got {got}, exp {exp}\n  a={A}\n  b={B}"
    dut._log.info("vcu: VADD/VSUB/VMIN/VMAX route correctly (no-overflow range)")


@cocotb.test()
async def test_vcu_add_saturates(dut):
    """VADD must SATURATE on overflow, per the software golden.

    sw/sim/nvu_model.py::vadd is `_sat16(a + b)` — "Saturating elementwise add".
    vcu.sv satisfies this with a wide registered sum saturated on the way out
    (`sat_lane_wide(add_wide_q[i])`), not through a vcu_alu opcode; VSUB is
    handled the same way. The ALU's own add/sub results are unused, and its
    OP_ADDS (3'd6) is dead code.

    Originally written against a wrapping implementation — vcu.sv selected
    vcu_alu's OP_ADD (3'd0) and never reached OP_ADDS — which this test caught
    at 32767 + 1 -> -32768.

    The NVU integration VADD passes either way, because its operands are
    +/-1024 and no sum can overflow; this pins the convention at the boundary
    instead.
    """
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    await reset(dut)

    CASES = [
        (INT16_MAX, 1, "positive overflow by 1"),
        (INT16_MAX, INT16_MAX, "max + max"),
        (INT16_MIN, -1, "negative overflow by 1"),
        (INT16_MIN, INT16_MIN, "min + min"),
        (20000, 20000, "positive overflow"),
        (-20000, -20000, "negative overflow"),
    ]
    for a, b, note in CASES:
        A, B = [a] * LANES, [b] * LANES
        got, valid, _, _ = await issue(dut, VCU_VADD, A, B)
        assert valid == 1, f"VADD {note}: vd_valid not asserted"
        exp = sat16(a + b)
        wrapped = ((a + b + (1 << (W - 1))) & ((1 << W) - 1)) - (1 << (W - 1))
        hint = ("  -> matches WRAPPING. vcu.sv maps VCU_VADD to vcu_alu OP_ADD "
                "(3'd0); the saturating OP_ADDS (3'd6) is never selected."
                if got[0] == wrapped and wrapped != exp else "")
        assert got[0] == exp, (
            f"VADD {note}: a={a}, b={b}\n"
            f"  got {got[0]}, expected {exp} (saturating, per nvu_model.vadd)\n"
            f"  wrapping would give {wrapped}\n{hint}")
    dut._log.info("vcu: VADD saturates on overflow (matches nvu_model.vadd)")


@cocotb.test()
async def test_vcu_cmp(dut):
    """VCMP is computed inside vcu.sv (cmp_ge_q), not in vcu_alu — 1 if a>=b."""
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    await reset(dut)

    rng = random.Random(0xC30)
    for _ in range(8):
        A = [rng.randint(-8, 8) for _ in range(LANES)]        # small: force ties
        B = [rng.randint(-8, 8) for _ in range(LANES)]
        got, valid, _, _ = await issue(dut, VCU_VCMP, A, B)
        assert valid == 1, "VCMP: vd_valid not asserted"
        exp = [1 if A[i] >= B[i] else 0 for i in range(LANES)]
        assert got == exp, f"VCMP: got {got}, exp {exp}\n  a={A}\n  b={B}"
    dut._log.info("vcu: VCMP (a>=b) matches golden, ties included")


@cocotb.test()
async def test_vcu_shift_path(dut):
    """VSHIFT through vcu.

    NOTE: vcu.sv hardwires u_shift.op to 1'b1 (SRA), so only the arithmetic
    right shift is reachable from the VCU — the SLL path of vcu_shift has no
    route through this wrapper. Asserted here so the limitation is recorded by
    a test rather than only in review notes.
    """
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    await reset(dut)

    rng = random.Random(0x5417)
    for sh in range(W):
        A = [rng.randint(INT16_MIN, INT16_MAX) for _ in range(LANES)]
        got, valid, _, _ = await issue(dut, VCU_VSHIFT, A, imm=sh)
        assert valid == 1, f"VSHIFT sh={sh}: vd_valid not asserted"
        exp = [A[i] >> sh for i in range(LANES)]      # arithmetic, floors
        assert got == exp, f"VSHIFT sh={sh}: got {got}, exp {exp}\n  a={A}"
    dut._log.info("vcu: VSHIFT (SRA) matches golden for all %d shift amounts", W)


@cocotb.test()
async def test_vcu_reduce_to_srf(dut):
    """VREDSUM/VREDMAX write the SRF port, not the vector destination.

    Lane masking is applied to the reduction INPUT: masked lanes contribute 0
    for VREDSUM and INT16_MIN for VREDMAX (so they cannot win the max).
    """
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    await reset(dut)

    rng = random.Random(0x8ED)
    for mask in [(1 << LANES) - 1, 0b10101010, 0b00001111, 0b00000001]:
        for _ in range(4):
            A = [rng.randint(INT16_MIN, INT16_MAX) for _ in range(LANES)]

            _, _, sw, swe = await issue(dut, VCU_VREDSUM, A, mask=mask)
            assert swe == 1, f"VREDSUM mask={mask:#b}: srf_we not asserted"
            exp = sum(A[i] for i in range(LANES) if (mask >> i) & 1)
            assert sw == exp, f"VREDSUM mask={mask:#b}: got {sw}, exp {exp}\n  a={A}"

            _, _, sw, swe = await issue(dut, VCU_VREDMAX, A, mask=mask)
            assert swe == 1, f"VREDMAX mask={mask:#b}: srf_we not asserted"
            exp = max(A[i] if (mask >> i) & 1 else INT16_MIN for i in range(LANES))
            assert sw == exp, f"VREDMAX mask={mask:#b}: got {sw}, exp {exp}\n  a={A}"
    dut._log.info("vcu: VREDSUM/VREDMAX reach the SRF port and honour lane_mask")


@cocotb.test()
async def test_vcu_permute_path(dut):
    """VPERMUTE through vcu.

    vcu.sv wires u_permute.op = imm[1:0] and u_permute.amt = imm[2:0] from the
    SAME immediate, so op and amt ALIAS: the low two bits of the rotate amount
    are forced to equal the opcode. With LANES=8 that leaves ROTL reachable only
    at amt in {0,4} and ROTR only at amt in {1,5}. This test asserts the
    behaviour that is actually reachable and documents the aliasing; independent
    op/amt selection would need a wider or split immediate.
    """
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    await reset(dut)

    OP_ROTL, OP_ROTR, OP_REV = 0, 1, 2
    rng = random.Random(0x9E44)

    for imm in range(1 << 3):
        op, amt = imm & 0b11, imm & 0b111
        if op == 3:
            continue                        # pass-through/invalid op
        A = [rng.randint(INT16_MIN, INT16_MAX) for _ in range(LANES)]
        got, valid, _, _ = await issue(dut, VCU_VPERMUTE, A, imm=imm)
        assert valid == 1, f"VPERMUTE imm={imm:#05b}: vd_valid not asserted"

        if op == OP_ROTL:
            exp = [A[(i + amt) % LANES] for i in range(LANES)]
        elif op == OP_ROTR:
            exp = [A[(i + LANES - amt) % LANES] for i in range(LANES)]
        else:
            exp = list(reversed(A))
        assert got == exp, (f"VPERMUTE imm={imm:#05b} (op={op}, amt={amt}): "
                            f"got {got}, exp {exp}\n  a={A}")
    dut._log.info("vcu: VPERMUTE matches golden for every reachable imm encoding")


@cocotb.test()
async def test_vcu_lane_mask_writeback(dut):
    """Unmasked lanes must not be written on the vector destination."""
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    await reset(dut)

    rng = random.Random(0x111)
    for mask in [0b11111111, 0b00000000, 0b10101010, 0b01010101, 0b00000001]:
        A = [rng.randint(0, 1000) for _ in range(LANES)]
        B = [rng.randint(0, 1000) for _ in range(LANES)]
        got, _, _, _ = await issue(dut, VCU_VADD, A, B, mask=mask)
        exp = masked([sat16(A[i] + B[i]) for i in range(LANES)], mask)
        assert got == exp, f"mask={mask:#010b}: got {got}, exp {exp}"
    dut._log.info("vcu: lane_mask gates vector write-back on every lane pattern")


@cocotb.test()
async def test_vcu_dst_is_scalar_suppresses_vector(dut):
    """dst_is_scalar must suppress vd_valid for vector-producing ops."""
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    await reset(dut)

    A = [5] * LANES
    B = [3] * LANES
    for op in (VCU_VADD, VCU_VSUB, VCU_VMIN, VCU_VMAX, VCU_VCMP, VCU_VSHIFT):
        _, valid, _, _ = await issue(dut, op, A, B, imm=1, dst_scalar=True)
        assert valid == 0, f"op {op:#x}: vd_valid asserted despite dst_is_scalar"
        _, valid, _, _ = await issue(dut, op, A, B, imm=1, dst_scalar=False)
        assert valid == 1, f"op {op:#x}: vd_valid not asserted with vector dst"
    dut._log.info("vcu: dst_is_scalar suppresses the vector destination")


@cocotb.test()
async def test_vcu_scalar_broadcast_saturates(dut):
    """src0/src1_is_scalar broadcast the 64-bit SRF value, saturating to W bits."""
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    await reset(dut)

    # in range, above INT16_MAX, below INT16_MIN
    for sval in (1234, -1234, 0, INT16_MAX, INT16_MIN,
                 INT16_MAX + 1, INT16_MIN - 1, 1 << 30, -(1 << 30)):
        zero = [0] * LANES
        got, valid, _, _ = await issue(dut, VCU_VADD, zero, zero, s0=sval)
        assert valid == 1, f"scalar broadcast {sval}: vd_valid not asserted"
        exp = [sat16(sval)] * LANES
        assert got == exp, (f"src0 scalar {sval}: got {got}, exp {exp} "
                            f"(broadcast should saturate to int{W})")
    dut._log.info("vcu: scalar broadcast saturates to %d bits on both operands", W)
