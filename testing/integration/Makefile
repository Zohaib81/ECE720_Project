# =====================================================================
# File:        testing/integration/Makefile
# Owner:       guneet.matharu
# Purpose:     cocotb + Verilator runner for the integration rungs
# Usage:       make TEST=mmu      (MIB -> MMU -> MMEM matmul vs golden)
#              make TEST=nvu      (MMEM -> NVU -> NMEM/MIB nonlinearities)
#              make TEST=chain    (MATMUL -> SOFTMAX chained through npe_top)
#              make all_integration
# =====================================================================
TOPLEVEL_LANG ?= verilog
SIM           ?= verilator

REPO   := $(abspath $(shell pwd)/../..)
RTL    := $(REPO)/rtl
TABLES := $(REPO)/sw/sim/tables
PKG    := $(RTL)/common/npe_pkg.sv

MMU_SRCS := $(RTL)/mmu/mac.sv $(RTL)/mmu/adder_tree.sv $(RTL)/mmu/pe.sv \
            $(RTL)/mmu/mmu_pipeline.sv $(RTL)/mmu/mmu_top.sv
NVU_SRCS := $(RTL)/nvu/vcu_alu.sv $(RTL)/nvu/vcu_mult.sv $(RTL)/nvu/vcu_shift.sv \
            $(RTL)/nvu/vcu_reduce.sv $(RTL)/nvu/vcu_permute.sv $(RTL)/nvu/pwl_unit.sv \
            $(RTL)/nvu/vcu.sv $(RTL)/nvu/vrf.sv $(RTL)/nvu/srf.sv $(RTL)/nvu/scu.sv \
            $(RTL)/nvu/lsu.sv $(RTL)/nvu/mpc.sv $(RTL)/nvu/nvu_top.sv
MEM_SRCS := $(RTL)/mem/mib.sv $(RTL)/mem/mmem.sv $(RTL)/mem/nmem.sv \
            $(RTL)/mem/data_permute.sv $(RTL)/mem/arbiter.sv \
            $(RTL)/mem/ext_mem_model.sv $(RTL)/mem/mru.sv $(RTL)/mem/mwu.sv

TEST ?= mmu

ifeq ($(TEST),mmu)
  VERILOG_SOURCES := $(PKG) $(MMU_SRCS) $(RTL)/mem/mib.sv $(RTL)/mem/mmem.sv tb_mmu.sv
  TOPLEVEL := tb_mmu
  MODULE := test_mmu_matmul
else ifeq ($(TEST),nvu)
  VERILOG_SOURCES := $(PKG) $(NVU_SRCS) $(RTL)/mem/mib.sv $(RTL)/mem/mmem.sv \
                     $(RTL)/mem/nmem.sv $(RTL)/mem/data_permute.sv tb_nvu.sv
  TOPLEVEL := tb_nvu
  MODULE := test_nvu_funcs
  COMPILE_ARGS += -GMPROG_FILE='"$(REPO)/sw/compiler/build/nvu_prog.hex"'
  COMPILE_ARGS += -GGELU_FILE='"$(TABLES)/gelu.hex"' \
                  -GEXP_FILE='"$(TABLES)/exp.hex"' \
                  -GRSQRT_FILE='"$(TABLES)/rsqrt.hex"'
else ifeq ($(TEST),chain)
  VERILOG_SOURCES := $(PKG) $(MMU_SRCS) $(NVU_SRCS) $(MEM_SRCS) \
                     $(RTL)/mem/icu.sv $(RTL)/top/npe_top.sv tb_npe.sv
  TOPLEVEL := tb_npe
  MODULE := test_chain
  COMPILE_ARGS += -GMPROG_FILE='"$(REPO)/sw/compiler/build/nvu_prog.hex"'
  COMPILE_ARGS += -GGELU_FILE='"$(TABLES)/gelu.hex"' \
                  -GEXP_FILE='"$(TABLES)/exp.hex"' \
                  -GRSQRT_FILE='"$(TABLES)/rsqrt.hex"'
else
  $(error unknown TEST '$(TEST)')
endif

EXTRA_ARGS += --trace --trace-structs

# Elaborate the RTL at the simulation size (NUM_PE_SIM) rather than the paper
# size. Requires the `ifdef SIM guard in npe_pkg.sv (NUM_PE = NUM_PE_SIM when
# SIM is defined); harmless until that lands.
COMPILE_ARGS += +define+SIM

# Redirect the Verilator build out of the repo path (which contains a space that
# Verilator's generated Makefile can't build in). Per-test subdir also avoids one
# target's compiled top being reused by another.
SIM_BUILD := $(HOME)/cocotb_sim_build/integration_$(TEST)

include $(shell cocotb-config --makefiles)/Makefile.sim

.PHONY: all_integration
all_integration:
	@for t in mmu nvu chain; do \
	  echo "=== integration: $$t ==="; \
	  $(MAKE) --no-print-directory TEST=$$t || exit 1; \
	done
	@echo "ALL INTEGRATION TESTS PASSED"
