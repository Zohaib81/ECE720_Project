# =====================================================================
# File:        testing/e2e/Makefile
# Owner:       sean.hua
# Purpose:     run the compiled BERT encoder end-to-end on npe_top
# Usage:       (1) cd sw && python3 compiler/encoder_program.py --seq 16
#              (2) cd testing/e2e && make
# =====================================================================
TOPLEVEL_LANG ?= verilog
SIM           ?= verilator

REPO   := $(abspath $(shell pwd)/../..)
RTL    := $(REPO)/rtl
TABLES := $(REPO)/sw/sim/tables
BUILD  := $(REPO)/sw/compiler/build

COMMON := $(RTL)/common/npe_pkg.sv \
          $(RTL)/common/handshake_if.sv

VERILOG_SOURCES := $(COMMON) \
  $(RTL)/mmu/mac.sv $(RTL)/mmu/adder_tree.sv $(RTL)/mmu/pe.sv \
  $(RTL)/mmu/mmu_pipeline.sv $(RTL)/mmu/mmu_top.sv \
  $(RTL)/nvu/vcu_alu.sv $(RTL)/nvu/vcu_mult.sv $(RTL)/nvu/vcu_shift.sv \
  $(RTL)/nvu/vcu_reduce.sv $(RTL)/nvu/vcu_permute.sv $(RTL)/nvu/pwl_unit.sv \
  $(RTL)/nvu/vcu.sv $(RTL)/nvu/vrf.sv $(RTL)/nvu/srf.sv $(RTL)/nvu/scu.sv \
  $(RTL)/nvu/lsu.sv $(RTL)/nvu/mpc.sv $(RTL)/nvu/nvu_top.sv \
  $(RTL)/mem/mib.sv $(RTL)/mem/mmem.sv $(RTL)/mem/nmem.sv \
  $(RTL)/mem/data_permute.sv $(RTL)/mem/arbiter.sv \
  $(RTL)/mem/ext_mem_model.sv $(RTL)/mem/mru.sv $(RTL)/mem/mwu.sv \
  $(RTL)/mem/icu.sv $(RTL)/top/npe_top.sv \
  $(REPO)/testing/integration/tb_npe.sv

TOPLEVEL := tb_npe
MODULE   := test_encoder

COMPILE_ARGS += -GPROG_FILE='"$(BUILD)/program.hex"' \
                -GEXT_INIT='"$(BUILD)/ext_mem.hex"' \
                -GMPROG_FILE='"$(BUILD)/nvu_prog.hex"' \
                -GGELU_FILE='"$(TABLES)/gelu.hex"' \
                -GEXP_FILE='"$(TABLES)/exp.hex"' \
                -GRSQRT_FILE='"$(TABLES)/rsqrt.hex"'

# no --trace here: a multi-million-cycle run would produce a gigantic VCD.
# For debugging, re-add EXTRA_ARGS += --trace and shrink --seq.

include $(shell cocotb-config --makefiles)/Makefile.sim
