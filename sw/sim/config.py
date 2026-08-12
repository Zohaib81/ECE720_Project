# =====================================================================
# File:        sw/sim/config.py
# Owner:       akhatgar
# Purpose:     global parameters (NUM_PE, VRWIDTH, widths, BERT dims)
# Depends on:  -
# Integration: imported everywhere in sw/; mirrored by rtl/common/npe_pkg.sv
# Tested by:   implicit (every other test imports from here)
# Tools:       numpy
# =====================================================================
"""
Single source of truth for every numeric parameter in the project.

The SW model imports these; rtl/common/npe_pkg.sv (zsaghir) mirrors the same
values as SystemVerilog `localparam`s. If a number changes, it changes HERE
first and npe_pkg.sv is updated in the same merge request. Paper section refs
in comments so each value is traceable to Khan et al., NPE, FPGA '21
(arXiv:2104.06535).
"""

# ---------------------------------------------------------------------
# MMU — matrix multiply unit (paper §5.3)
# ---------------------------------------------------------------------
NUM_PE        = 128     # processing elements (§5.3: "128 PEs")
MACS_PER_PE   = 16      # MACs per PE  (§5.3: "16 MAC units each")
NUM_MULT      = NUM_PE * MACS_PER_PE   # = 2048 multipliers total (§5.3)

# For *RTL simulation* we shrink the array so sims are fast; the SW model
# always uses the paper value for paper reproductions. predict_rtl_cycles()
# uses the SIM machine below, which MUST track rtl/common/npe_pkg.sv
# (guarded by test_perf_model.test_sim_machine_mirrors_npe_pkg — added after
# the RTL moved to 16 PEs while the model still assumed 8, skewing the
# measured/predicted ratio to 0.79).
NUM_PE_SIM    = 16      # mirrors npe_pkg.sv NUM_PE_SIM

# ---------------------------------------------------------------------
# Data widths / fixed-point (paper §4.1.3, §5.4)
# ---------------------------------------------------------------------
# MMU operand width: 8 or 16. MMEM (MMU scratchpad) is ALWAYS 16-bit (§5.4),
# so every NVU op reads 16-bit. NVU intermediates widen to 32/64 (§4.1.3).
MMU_WIDTH     = 16      # default operand width (also support 8)
MMEM_WIDTH    = 16      # §5.4: MMU writes 16-bit
NVU_WIDTHS    = (8, 16, 32, 64)   # widths the NVU/VCU must handle (§4.1.3)

# Fixed-point fraction bits per width (TUNE in fixed_point.py against accuracy).
# Provisional starting point; not part of the ISA encoding on purpose.
FRAC_BITS = {8: 4, 16: 8, 32: 16, 64: 32}

# ---------------------------------------------------------------------
# NVU — nonlinear vector unit (paper §6)
# ---------------------------------------------------------------------
VRWIDTH       = 512     # vector lane width = the NVU size knob (paper sweeps 256/512/1024)
LANES         = VRWIDTH // MMEM_WIDTH   # = 32 elements/vector op (npe_pkg: VRWIDTH/ELEM_W)
NUM_VREGS     = 32      # vector registers (§6.7: "32 ... registers")
NVU_DISPATCH  = 5       # max micro-ops dispatched per cycle by the MPC (§6.1)

# MRU/MWU external-bus width in elements (mirrors npe_pkg.sv BUS_ELEMS)
BUS_ELEMS     = 8

# ---------------------------------------------------------------------
# PWL approximation (paper §4.2, Algorithm 1)
# ---------------------------------------------------------------------
PWL_MAX_SEGMENTS = 32   # table capacity; mirrors npe_pkg.sv (raised 16->32 with the 30-seg rsqrt fit)
PWL_FUNCS        = ("gelu", "exp", "rsqrt")   # nonlinearities approximated via PWL

# ---------------------------------------------------------------------
# BERT-Base workload (paper §3.2; HuggingFace bert-base-uncased)
# ---------------------------------------------------------------------
HIDDEN        = 768     # model / hidden dim (H)
HEADS         = 12      # attention heads
HEAD_DIM      = HIDDEN // HEADS   # = 64 (Dh)
FFN_DIM       = 3072    # feed-forward inner dim (F = 4*H)
NUM_LAYERS    = 12      # encoder layers (PRIMARY target = 1 layer end-to-end)

# Sequence lengths the paper evaluates (§7/§8): we target 64 and 128 first.
SEQ_LENS      = (64, 128)
SEQ_LEN       = 128     # default for golden generation

# sqrt(HEAD_DIM) used in attention scaling; with Dh=64, sqrt=8 -> right-shift 3.
ATTN_SCALE_SHIFT = 3    # MATMUL SCALE_EN imm for Q*K^T (see sw/docs/isa_spec.md §3.2)

# ---------------------------------------------------------------------
# Memory ids (must match sw/docs/isa_spec.md §1.1 and rtl/mem/icu.sv decode)
# ---------------------------------------------------------------------
MEM_EXT, MEM_MIB, MEM_MMEM, MEM_NMEM = 0, 1, 2, 3
