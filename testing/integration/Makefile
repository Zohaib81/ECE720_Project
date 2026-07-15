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

# RELATIVE paths (from testing/integration/) — the repo path contains a space
# (ECE720 Project), and Make splits unquoted absolute paths on it. A literal
# "../../rtl/..." string has no space, so Make keeps each source as one token;
# Verilator resolves the "../.." to the real (spaced) path itself at open time.
RTL    := ../../rtl
SW     := ../../sw
TABLES := $(SW)/sim/tables
PKG    := $(RTL)/common/npe_pkg.sv $(RTL)/common/handshake_if.sv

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
  COMPILE_ARGS += -GMPROG_FILE='"$(SW)/compiler/build/nvu_prog.hex"'
  COMPILE_ARGS += -GGELU_FILE='"$(TABLES)/gelu.hex"' \
                  -GEXP_FILE='"$(TABLES)/exp.hex"' \
                  -GRSQRT_FILE='"$(TABLES)/rsqrt.hex"'
else ifeq ($(TEST),chain)
  VERILOG_SOURCES := $(PKG) $(MMU_SRCS) $(NVU_SRCS) $(MEM_SRCS) \
                     $(RTL)/mem/icu.sv $(RTL)/top/npe_top.sv tb_npe.sv
  TOPLEVEL := tb_npe
  MODULE := test_chain
  COMPILE_ARGS += -GMPROG_FILE='"$(SW)/compiler/build/nvu_prog.hex"'
  COMPILE_ARGS += -GGELU_FILE='"$(TABLES)/gelu.hex"' \
                  -GEXP_FILE='"$(TABLES)/exp.hex"' \
                  -GRSQRT_FILE='"$(TABLES)/rsqrt.hex"'
else
  $(error unknown TEST '$(TEST)')
endif

# Tracing is OFF by default. --trace-structs dumps the MIB/MMEM memory arrays
# every timestep and effectively hangs the run. For a waveform, wipe the shared
# build root and opt in:  rm -rf $(HOME)/cocotb_sim_build && make TEST=mmu EXTRA_ARGS=--trace
# (wiping the whole root is required so the shared verilator.o is rebuilt with
#  matching trace support — otherwise the link fails.)
# EXTRA_ARGS += --trace

# Elaborate the RTL at the simulation size (NUM_PE_SIM) rather than the paper
# size. Requires the `ifdef SIM guard in npe_pkg.sv (NUM_PE = NUM_PE_SIM when
# SIM is defined); harmless until that lands.
COMPILE_ARGS += +define+SIM

# pwl_unit/mpc have benign width-mismatch lint warnings that Verilator otherwise
# treats as fatal (seg_idx index width, 32-vs-64-bit LANES math). Don't let them
# block the functional sim — flagged to zsaghir for a proper fix.
COMPILE_ARGS += -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND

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
