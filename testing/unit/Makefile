# =====================================================================
# File:        testing/unit/Makefile
# Owner:       guneet.matharu
# Purpose:     cocotb + Verilator runner for the NVU sub-block unit tests
# Usage:
#   make              # runs the vcu_alu test (default)
#   make TEST=reduce  # runs the vcu_reduce test
#   make clean
# Waveform: a dump.vcd is produced (open with gtkwave) thanks to --trace.
# =====================================================================
TOPLEVEL_LANG ?= verilog
SIM           ?= verilator

# rtl/nvu relative to testing/unit/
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
else
  $(error unknown TEST '$(TEST)' — use alu or reduce)
endif

# small sizes so sims are fast; must match LANES/W in the test files
COMPILE_ARGS += -GLANES=8 -GW=16
EXTRA_ARGS   += --trace

include $(shell cocotb-config --makefiles)/Makefile.sim
