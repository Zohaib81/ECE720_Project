# =====================================================================
# File:        testing/e2e/Makefile
# Owner:       sean.hua
# Purpose:     run the compiled BERT encoder end-to-end on npe_top
# Usage:       (1) cd sw && python3 compiler/encoder_program.py --seq 16
#              (2) cd testing/e2e && make
# =====================================================================
SIM ?= verilator
TOPLEVEL_LANG := verilog

REPO := $(abspath ../..)

# Compile package and interface first, then the remaining design.
PKG_IF_SOURCES := \
	$(REPO)/rtl/common/npe_pkg.sv \
	$(REPO)/rtl/common/handshake_if.sv

RTL_SOURCES := $(shell find $(REPO)/rtl -type f -name '*.sv' \
	! -path '$(REPO)/rtl/common/npe_pkg.sv' \
	! -path '$(REPO)/rtl/common/handshake_if.sv' \
	! -path '$(REPO)/rtl/top/npe_top_skeleton.sv' \
	| sort)

VERILOG_SOURCES := $(PKG_IF_SOURCES) $(RTL_SOURCES) $(REPO)/testing/e2e/tb_npe_top.sv
VERILOG_INCLUDE_DIRS := $(shell find $(REPO)/rtl -type d | sort)

# Cocotb 2.x names
COCOTB_TOPLEVEL := tb_npe_top
COCOTB_TEST_MODULES := test_encoder

# Cocotb 1.x compatibility
TOPLEVEL := $(COCOTB_TOPLEVEL)
MODULE := $(COCOTB_TEST_MODULES)

COCOTB_HDL_TIMEUNIT := 1ns
COCOTB_HDL_TIMEPRECISION := 1ps

# --timing is needed for delays/Timer support. Keep warnings fatal at first by
# removing -Wno-fatal after the integration is stable.
COMPILE_ARGS += --timing -Wno-fatal -DSIM

SIM_BUILD := sim_build/npe_encoder

include $(shell cocotb-config --makefiles)/Makefile.sim
