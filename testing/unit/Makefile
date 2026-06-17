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
ifeq ($(TEST),alu)
  VERILOG_SOURCES := $(RTL_NVU)/vcu_alu.sv
  TOPLEVEL        := vcu_alu
  MODULE          := test_vcu_alu
  COMPILE_ARGS    += -GLANES=8 -GW=16
else ifeq ($(TEST),reduce)
  VERILOG_SOURCES := $(RTL_NVU)/vcu_reduce.sv
  TOPLEVEL        := vcu_reduce
  MODULE          := test_vcu_reduce
  COMPILE_ARGS    += -GLANES=8 -GW=16
else ifeq ($(TEST),mult)
  VERILOG_SOURCES := $(RTL_NVU)/vcu_mult.sv
  TOPLEVEL        := vcu_mult
  MODULE          := test_vcu_mult
  COMPILE_ARGS    += -GLANES=8 -GW=16
else ifeq ($(TEST),shift)
  VERILOG_SOURCES := $(RTL_NVU)/vcu_shift.sv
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
else
  $(error unknown TEST '$(TEST)' — use alu, reduce, mult, shift, adder_tree, mac, or pe)
endif

EXTRA_ARGS += --trace
SIM_BUILD  := $(HOME)/cocotb_sim_build/$(TEST)

include $(shell cocotb-config --makefiles)/Makefile.sim
