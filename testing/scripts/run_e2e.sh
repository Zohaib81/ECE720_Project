#!/usr/bin/env bash
# =====================================================================
# File:        scripts/run_e2e.sh
# Owner:       zsaghir
# Purpose:     entry point: run the end-to-end encoder test
# Depends on:  testing/e2e/ (test_encoder.py, Makefile)
# Integration: CI + local
# Tools:       verilator, cocotb
# =====================================================================
#
# NOT YET WIRED. Exits non-zero on purpose: an unimplemented entry point must
# not report success, or run_all.sh reports a passing e2e tier that never ran
# anything (and the verification sign-off would claim coverage we don't have).
# Replace this with the real invocation once the e2e flow is wired up.

set -e
echo "run_e2e.sh is NOT WIRED UP YET"
exit 1
