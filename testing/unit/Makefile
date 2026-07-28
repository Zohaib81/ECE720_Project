# =====================================================================
# File:        testing/unit/Makefile
# Owner:       guneet.matharu
# Purpose:     cocotb + Verilator runner for the NVU and MMU sub-block unit tests
# Usage:
#   make                    # vcu_alu (default)
#   make TEST=reduce        # vcu_reduce
#   make TEST=mult          # vcu_mult
#   make TEST=shift         # vcu_shift
#   make TEST=adder_tree    # mmu/adder_tree
#   make TEST=mac           # mmu/mac
#   make TEST=pe            # mmu/pe
#   make TEST=pwl           # nvu/pwl_unit (via tb_pwl wrapper, all 3 tables)
#   make TEST=requant       # nvu/vcu VMUL requantize rounding (via tb_vcu)
#   make TEST=vcu           # nvu/vcu remaining result paths (via tb_vcu)
#   make TEST=vrf           # nvu/vrf
#   make TEST=srf           # nvu/srf
#   make TEST=scu           # nvu/scu
#   make TEST=permute       # nvu/vcu_permute
#   make clean
# Waveform: dump.vcd (open in gtkwave) via --trace.
# =====================================================================
TOPLEVEL_LANG ?= verilog
SIM           ?= verilator

# relative to testing/unit/
RTL_NVU    := ../../rtl/nvu
RTL_MMU    := ../../rtl/mmu
RTL_COMMON := ../../rtl/common

TEST ?= alu

# --- NVU compute blocks (8 lanes x 16-bit, golden inline in the test) ---
# These import npe_pkg (their W/LANES defaults come from MMEM_WIDTH/VRWIDTH),
# so the package must compile first; -G still overrides the defaults.
ifeq ($(TEST),alu)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv $(RTL_NVU)/vcu_alu.sv
  TOPLEVEL        := vcu_alu
  MODULE          := test_vcu_alu
  COMPILE_ARGS    += -GLANES=8 -GW=16
else ifeq ($(TEST),reduce)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv $(RTL_NVU)/vcu_reduce.sv
  TOPLEVEL        := vcu_reduce
  MODULE          := test_vcu_reduce
  COMPILE_ARGS    += -GLANES=8 -GW=16
else ifeq ($(TEST),mult)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv $(RTL_NVU)/vcu_mult.sv
  TOPLEVEL        := vcu_mult
  MODULE          := test_vcu_mult
  COMPILE_ARGS    += -GLANES=8 -GW=16
else ifeq ($(TEST),shift)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv $(RTL_NVU)/vcu_shift.sv
  TOPLEVEL        := vcu_shift
  MODULE          := test_vcu_shift
  COMPILE_ARGS    += -GLANES=8 -GW=16

# --- MMU compute blocks (sizes/widths read from the DUT in the test) ---
# adder_tree is self-contained (no npe_pkg); uses its own defaults N=16, IW=32.
else ifeq ($(TEST),adder_tree)
  VERILOG_SOURCES := $(RTL_MMU)/adder_tree.sv
  TOPLEVEL        := adder_tree
  MODULE          := test_adder_tree
# mac/pe import npe_pkg -> the package MUST be listed first. It defines
# ELEM_W=16 and ACC_W=48, which set the operand and accumulator widths.
else ifeq ($(TEST),mac)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv $(RTL_MMU)/mac.sv
  TOPLEVEL        := mac
  MODULE          := test_mac
else ifeq ($(TEST),pe)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv $(RTL_MMU)/adder_tree.sv $(RTL_MMU)/mac.sv $(RTL_MMU)/pe.sv
  TOPLEVEL        := pe
  MODULE          := test_pe

# --- NVU register files / scalar unit (flat ports, sized from npe_pkg) ---
else ifeq ($(TEST),vrf)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv $(RTL_NVU)/vrf.sv
  TOPLEVEL        := vrf
  MODULE          := test_vrf
else ifeq ($(TEST),srf)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv $(RTL_NVU)/srf.sv
  TOPLEVEL        := srf
  MODULE          := test_srf
else ifeq ($(TEST),scu)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv $(RTL_NVU)/scu.sv
  TOPLEVEL        := scu
  MODULE          := test_scu

# vcu_permute imports npe_pkg (W=MMEM_WIDTH, LANES=VRWIDTH/W by default)
else ifeq ($(TEST),permute)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv $(RTL_NVU)/vcu_permute.sv
  TOPLEVEL        := vcu_permute
  MODULE          := test_vcu_permute
  COMPILE_ARGS    += -GLANES=8 -GW=16

# pwl_unit has handshake_if ports -> drive it through the flat tb_pwl wrapper.
# It $readmemh's the tables from the sim run dir, so copy them in before building.
else ifeq ($(TEST),pwl)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv $(RTL_COMMON)/handshake_if.sv \
                     $(RTL_NVU)/pwl_unit.sv tb_pwl.sv
  TOPLEVEL        := tb_pwl
  MODULE          := test_pwl_unit
  $(shell cp ../../sw/sim/tables/*.hex .)
  # pwl_unit has benign width-mismatch lint that Verilator otherwise treats as
  # fatal; don't let it block the functional test (flagged to zsaghir).
  COMPILE_ARGS    += -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND

# vcu has handshake_if ports (the PWL channel) -> drive it through tb_vcu, which
# ties that channel off. Pulls in every functional unit vcu instantiates. This
# target covers the VMUL requantize shift, which the per-unit tests never reach:
# vcu_mult emits the raw product and the >>imm rounding happens in vcu.sv.
else ifeq ($(TEST),requant)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv $(RTL_COMMON)/handshake_if.sv \
                     $(RTL_NVU)/vcu_alu.sv $(RTL_NVU)/vcu_mult.sv \
                     $(RTL_NVU)/vcu_shift.sv $(RTL_NVU)/vcu_reduce.sv \
                     $(RTL_NVU)/vcu_permute.sv $(RTL_NVU)/vcu.sv tb_vcu.sv
  TOPLEVEL        := tb_vcu
  MODULE          := test_vcu_requant
  COMPILE_ARGS    += -GLANES=8 -GW=16
  # same benign width lint as the pwl target (vcu mixes 16/64-bit scalar paths)
  COMPILE_ARGS    += -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND

# same tb_vcu wrapper, the remaining result-selection paths: ALU ops, VCMP
# (computed in vcu.sv itself), VSHIFT, reductions to the SRF port, permute,
# lane masking, dst_is_scalar routing, and scalar broadcast saturation.
else ifeq ($(TEST),vcu)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv $(RTL_COMMON)/handshake_if.sv \
                     $(RTL_NVU)/vcu_alu.sv $(RTL_NVU)/vcu_mult.sv \
                     $(RTL_NVU)/vcu_shift.sv $(RTL_NVU)/vcu_reduce.sv \
                     $(RTL_NVU)/vcu_permute.sv $(RTL_NVU)/vcu.sv tb_vcu.sv
  TOPLEVEL        := tb_vcu
  MODULE          := test_vcu_ops
  COMPILE_ARGS    += -GLANES=8 -GW=16
  COMPILE_ARGS    += -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND
else
  $(error unknown TEST '$(TEST)' — use alu, reduce, mult, shift, adder_tree, mac, pe, pwl, requant, vcu, vrf, srf, scu, or permute)
endif

EXTRA_ARGS += --trace
SIM_BUILD  := $(HOME)/cocotb_sim_build/$(TEST)

include $(shell cocotb-config --makefiles)/Makefile.sim
