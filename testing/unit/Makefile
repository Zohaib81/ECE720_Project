# =====================================================================
# File:        testing/unit/Makefile
# Owner:       guneet.matharu
# Purpose:     cocotb + Verilator runner for the NVU sub-block unit tests
# Usage:
#   make                # vcu_alu (default)
#   make TEST=reduce    # vcu_reduce
#   make TEST=mult      # vcu_mult
#   make TEST=shift     # vcu_shift
#   make clean
# Waveform: dump.vcd (open in gtkwave) via --trace.
# =====================================================================
TOPLEVEL_LANG ?= verilog
SIM           ?= verilator

RTL := ../../rtl/nvu

TEST ?= alu

ifeq ($(TEST),alu)
  VERILOG_SOURCES := $(RTL)/vcu_alu.sv
  TOPLEVEL        := vcu_alu
  MODULE          := test_vcu_alu
else ifeq ($(TEST),reduce)
  VERILOG_SOURCES := $(RTL)/vcu_reduce.sv
  TOPLEVEL        := vcu_reduce
  MODULE          := test_vcu_reduce
else ifeq ($(TEST),mult)
  VERILOG_SOURCES := $(RTL)/vcu_mult.sv
  TOPLEVEL        := vcu_mult
  MODULE          := test_vcu_mult
else ifeq ($(TEST),shift)
  VERILOG_SOURCES := $(RTL)/vcu_shift.sv
  TOPLEVEL        := vcu_shift
  MODULE          := test_vcu_shift
else
  $(error unknown TEST '$(TEST)' — use alu, reduce, mult, or shift)
endif

# small sizes so sims are fast; must match LANES/W in the test files
COMPILE_ARGS += -GLANES=8 -GW=16
EXTRA_ARGS   += --trace

include $(shell cocotb-config --makefiles)/Makefile.sim
