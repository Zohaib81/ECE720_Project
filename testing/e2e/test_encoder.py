# =====================================================================
# File:        verif/e2e/test_encoder.py
# Owner:       sean.hua
# Purpose:     end-to-end: run full encoder, compare vs golden
# Depends on:  compiler/encoder_program.py, rtl/top/npe_top.sv, verif/common/
# Integration: this is L10
# Tested by:   every intermediate == golden; cycles vs perf_model
# Tools:       cocotb, verilator
# =====================================================================

# TODO(sean.hua): load encoder hex into ICU, run npe_top, compare all intermediates.
