# =====================================================================
# File:        sw/sim/pwl_fixed.py
# Owner:       akhatgar
# Purpose:     BIT-EXACT fixed-point PWL evaluation (mirrors rtl/nvu/pwl_unit.sv)
# Depends on:  pwl.py (float knot generation), numpy
# Integration: the integer math here IS the spec for pwl_unit.sv — both do:
#              segment find (priority encode) -> dx*slope >>> 8 -> + kv, sat16.
#              gen_knot_tables.py freezes tables; nvu_model.py calls eval_fixed.
# Tested by:   sw/sim/tests/test_pwl_fixed.py; RTL cross-checked by
#              testing/unit/test_pwl_unit.py against this exact function
# Tools:       pytest, numpy
# =====================================================================
"""
Fixed-point PWL: the hardware-faithful version of pwl.py.

Everything is Q8.8 int16 (knot x, knot value) except the per-segment SLOPE,
also Q8.8 int16, precomputed so the hardware needs NO divider (Algorithm 1's
delta-divide is folded into the table):

    y = kv[i] + ((x - kx[i]) * slope[i]) >> 8        (arithmetic shift, sat16)

Segment find is Algorithm 2 (priority encoder): largest i with x >= kx[i].
Inputs outside the table range clamp to the end knots.

This file is the SPEC: if the RTL and this function ever disagree, the RTL is
wrong (or the tables differ). Keep the arithmetic primitive — int ops only.
"""
import numpy as np

FRAC = 8
Q1 = 1 << FRAC


def q(x):
    """float -> Q8.8 int (round-half-up, saturate int16)."""
    v = np.floor(np.asarray(x, dtype=np.float64) * Q1 + 0.5).astype(np.int64)
    return np.clip(v, -32768, 32767)


def dq(c):
    """Q8.8 int -> float."""
    return np.asarray(c, dtype=np.float64) / Q1


def build_table(kx_f, kv_f, max_segs=32):
    """
    Float knots (from pwl.gen_knots) -> integer table dict:
      nseg, kx[int16 x max_segs], kv[int16 x max_segs], slope[int16 x max_segs]
    slope[i] = round( (kv[i+1]-kv[i]) * 256 / (kx[i+1]-kx[i]) )  on the Q8.8 codes.
    Capacity: max_segs knot slots -> up to (max_segs - 1) segments; the last
    slope slot is padding. Unused kx entries are sentinel +32767 so the priority
    encoder never picks them.
    """
    kxq = q(kx_f)
    kvq = q(kv_f)
    # drop degenerate segments created by quantization (same kx code)
    keep = np.concatenate([[True], np.diff(kxq) > 0])
    kxq, kvq = kxq[keep], kvq[keep]
    nseg = len(kxq) - 1
    # N segments need N+1 knots. The table holds `max_segs` knot slots, so the
    # usable capacity is max_segs-1 segments. Assert on the KNOT count (not the
    # segment count) and fail loudly rather than silently dropping the last knot
    # at the maximum segment count.
    assert 0 < nseg + 1 <= max_segs, (
        f"PWL needs {nseg + 1} knots but the table holds {max_segs} slots; "
        f"reduce to <= {max_segs - 1} segments or grow the table format"
    )
    slope = np.zeros(max_segs, dtype=np.int64)
    kx = np.full(max_segs, 32767, dtype=np.int64)
    kv = np.zeros(max_segs, dtype=np.int64)
    kx[: nseg + 1] = kxq          # all nseg+1 knots fit (asserted above)
    kv[: nseg + 1] = kvq
    for i in range(nseg):
        num = (kvq[i + 1] - kvq[i]) * Q1
        den = kxq[i + 1] - kxq[i]
        s = int(np.floor(num / den + 0.5))
        slope[i] = max(-32768, min(32767, s))
    return {"nseg": nseg, "kx": kx, "kv": kv, "slope": slope}


def eval_fixed(x_q, table):
    """
    Evaluate the PWL at Q8.8 code(s) x_q. Pure integer; mirrors pwl_unit.sv:
      1) clamp x into [kx[0], kx[nseg]]
      2) i = largest segment with x >= kx[i]        (priority encoder)
      3) y = sat16( kv[i] + ((x - kx[i]) * slope[i]) >> 8 )
    At/above the top knot the CLAMP SEGMENT is selected and kv[nseg] returned
    directly — matching the hardware's zero-slope clamp. (Extrapolating the last
    interior segment instead is wrong whenever its quantized slope can't land on
    kv[nseg]; rsqrt's nearly-flat tail quantizes to slope 0, which exposed this.)
    """
    x = np.asarray(x_q, dtype=np.int64)
    nseg = table["nseg"]
    kx, kv, slope = table["kx"], table["kv"], table["slope"]
    xc = np.clip(x, kx[0], kx[nseg])
    # segment index: count of knots (0..nseg-1) that are <= xc, minus 1
    idx = np.searchsorted(kx[: nseg + 1], xc, side="right") - 1
    idx = np.clip(idx, 0, nseg - 1)
    dx = xc - kx[idx]
    y = kv[idx] + ((dx * slope[idx]) >> FRAC)   # numpy >> on int64 = arithmetic
    y = np.where(xc >= kx[nseg], kv[nseg], y)   # clamp segment at the top knot
    return np.clip(y, -32768, 32767)


def table_to_hexfile(table, path, max_segs=32):
    """
    $readmemh image consumed by pwl_unit.sv. Layout (one 16-bit word per line):
      word 0          : nseg
      words 1..32     : kx[0..31]
      words 33..64    : kv[0..31]
      words 65..96    : slope[0..31]
    """
    def h(v):
        return format(int(v) & 0xFFFF, "04x")
    lines = [h(table["nseg"])]
    for arr in (table["kx"], table["kv"], table["slope"]):
        lines += [h(v) for v in arr[:max_segs]]
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")


def hexfile_to_table(path):
    """Inverse of table_to_hexfile (used by tests and nvu_model)."""
    raw = [int(l, 16) for l in open(path) if l.strip() and not l.startswith("//")]
    def signed(v):
        return v - 65536 if v >= 32768 else v
    nseg = raw[0]
    kx = np.array([signed(v) for v in raw[1:33]], dtype=np.int64)
    kv = np.array([signed(v) for v in raw[33:65]], dtype=np.int64)
    slope = np.array([signed(v) for v in raw[65:97]], dtype=np.int64)
    return {"nseg": nseg, "kx": kx, "kv": kv, "slope": slope}
