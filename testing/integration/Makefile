# =====================================================================
# File:        testing/integration/Makefile
# Owner:       guneet.matharu
# Purpose:     cocotb + Verilator runner for NPE integration (multi-block) tests
# Usage:       make TEST=gelu         # PWL unit GELU path vs software golden
#              make TEST=mmu_matmul   # MMU matmul control+datapath vs mmu_model
# Depends on:  testing/integration/*.py, tb_*.sv, rtl/*, cocotb, verilator
# Tools:       cocotb + verilator
# =====================================================================
TOPLEVEL_LANG ?= verilog
SIM           ?= verilator
RTL_COMMON := ../../rtl/common
RTL_NVU    := ../../rtl/nvu
RTL_MMU    := ../../rtl/mmu

TEST ?= gelu
ifeq ($(TEST),gelu)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv $(RTL_COMMON)/handshake_if.sv $(RTL_NVU)/pwl_unit.sv tb_pwl_unit.sv
  TOPLEVEL := tb_pwl_unit
  MODULE   := test_gelu_path
else ifeq ($(TEST),mmu_matmul)
  VERILOG_SOURCES := $(RTL_COMMON)/npe_pkg.sv \
                     $(RTL_MMU)/adder_tree.sv $(RTL_MMU)/mac.sv $(RTL_MMU)/pe.sv \
                     $(RTL_MMU)/mmu_pipeline.sv $(RTL_MMU)/mmu_top.sv
  TOPLEVEL := mmu_top
  MODULE   := test_mmu_matmul
  COMPILE_ARGS += -GNUM_PE=8
else
  $(error unknown TEST '$(TEST)' — use gelu or mmu_matmul)
endif

EXTRA_ARGS += --trace
SIM_BUILD := $(HOME)/cocotb_sim_build/integration_$(TEST)
include $(shell cocotb-config --makefiles)/Makefile.sim
