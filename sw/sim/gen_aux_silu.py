# =====================================================================
# File:        sw/sim/gen_aux_silu.py
# Owner:       akhatgar
# Purpose:     WEEK-9 EXTENSIBILITY DEMO (paper section 9): add a brand-new
#              nonlinearity (SiLU/Swish) with ONLY a new coefficient table and
#              a 9-line microprogram — zero RTL changes. This directly tests
#              the paper's "flexible enough to adapt without reconfiguring"
#              claim.
# Usage:       python sim/gen_aux_silu.py   (writes tables/silu.hex)
#              then rebuild microprograms:  python compiler/microasm.py
# Tools:       numpy
# =====================================================================
import os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pwl, pwl_fixed

def silu(x):
    x = np.asarray(x, dtype=np.float64)
    return x / (1.0 + np.exp(-x))

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "tables", "silu.hex")
kx, kv = pwl.gen_knots(silu, x_range=(-8.0, 8.0), max_err=0.004, max_segments=30)
table = pwl_fixed.build_table(kx, kv)
pwl_fixed.table_to_hexfile(table, OUT)
xs = np.linspace(-8, 8, 4001)
err = float(np.max(np.abs(pwl_fixed.dq(pwl_fixed.eval_fixed(pwl_fixed.q(xs), table)) - silu(xs))))
print(f"silu: {table['nseg']} segments, worst fixed err {err:.4f} -> {OUT}")
print("Demo paths (sw/docs/extensibility_demo.md):")
print("  A. zero-RTL: rebuild with GELU_FILE=tables/silu.hex — the GELU op now")
print("     computes SiLU; compare against the silu golden.")
print("  B. resident 4th table: AUX_FILE param + one nlin_fns_e value (future).")
