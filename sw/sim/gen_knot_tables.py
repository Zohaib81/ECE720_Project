# =====================================================================
# File:        sw/sim/gen_knot_tables.py
# Owner:       akhatgar
# Purpose:     freeze the PWL knot tables: float knot gen -> fixed tables ->
#              sw/sim/tables/{gelu,exp,rsqrt}.hex (+ aux slot for week 9)
# Depends on:  pwl.py, pwl_fixed.py
# Integration: the .hex files are loaded by rtl/nvu/pwl_unit.sv ($readmemh)
#              and by nvu_model.py — single source of truth for both worlds.
# Tested by:   sw/sim/tests/test_pwl_fixed.py reloads and bounds the error
# Tools:       numpy
# =====================================================================
"""
Run:  python sim/gen_knot_tables.py        (from sw/)
Regenerating tables is a CONTRACT change: RTL + golden change together, so
commit the new .hex files and rerun the full unit suite afterwards.

Ranges (paper section 4.2.2: normalize/range-limit the input, denormalize out):
  gelu  on [-8, 8]   : saturates outside (gelu(x)=0 / x), microcode never needs it
  exp   on [-11, 0]  : softmax exponents are <= 0 after max-subtraction;
                       exp(-11) < 1 LSB of Q8.8, clamping below -11 reads as 0
  rsqrt on [1/64,100]: layernorm variance+eps range; wide + steep near 0, so
                       this table gets the most segments
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pwl          # noqa: E402
import pwl_fixed    # noqa: E402

OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "tables")

# (name, float fn, range, error target, segment budget[, relative-metric])
SPECS = [
    ("gelu",  pwl.gelu,  (-8.0, 8.0),     0.004, 30),
    ("exp",   pwl.fexp,  (-11.0, 0.0),    0.004, 30),
    # rsqrt: RELATIVE-error segmentation on the workload-sized domain.
    # Measured encoder variance+eps range is 0.38..9.1 real units (LN1 ~0.4,
    # LN2 ~6.4..9.1 across seq 16/32, multiple seeds); domain [0.125, 32] gives
    # ~3x headroom on both ends, clamping outside. Lifting the floor off 1/64
    # also removes the saturated Q8.8 slopes of the ultra-steep left edge. Relative metric keeps the tail's slope
    # codes nonzero (the old absolute-0.02 fit on (..,100] quantized the last
    # slopes to -1/0 -> up to 41% relative error past x=50, latent but wrong).
    ("rsqrt", pwl.rsqrt, (0.125, 32.0), 0.02, 31, True),
]


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    report = []
    for spec in SPECS:
        name, fn, rng, err, segs = spec[:5]
        rel = spec[5] if len(spec) > 5 else False
        kx, kv = pwl.gen_knots(fn, x_range=rng, max_err=err, max_segments=segs,
                               rel=rel)
        table = pwl_fixed.build_table(kx, kv)
        path = os.path.join(OUT_DIR, f"{name}.hex")
        pwl_fixed.table_to_hexfile(table, path)
        # measure worst-case error of the FIXED table vs the true function
        xs = np.linspace(rng[0], rng[1], 4001)
        got = pwl_fixed.dq(pwl_fixed.eval_fixed(pwl_fixed.q(xs), table))
        ref = fn(xs)
        worst = float(np.max(np.abs(got - ref)))
        report.append((name, table["nseg"], worst, path))
    for name, nseg, worst, path in report:
        print(f"{name:6s}: {nseg:2d} segments, worst fixed-point err = {worst:.4f}  -> {path}")


if __name__ == "__main__":
    main()
