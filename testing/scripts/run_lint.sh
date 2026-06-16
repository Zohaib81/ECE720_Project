#!/usr/bin/env bash
# =====================================================================
# File:        scripts/run_lint.sh
# Owner:       zsaghir
# Purpose:     entry point: run_lint
# Depends on:  -
# Integration: CI + local
# Tested by:   -
# Tools:       verilator, cocotb, pytest
# =====================================================================

set -e
shopt -s nullglob
REPO_ROOT="$(dirname "$0")/../.."

verilator --lint-only --sv \
  -Wall \
  "${REPO_ROOT}"/rtl/common/*.sv \
  "${REPO_ROOT}"/rtl/nvu/*.sv \
  "${REPO_ROOT}"/rtl/mmu/*.sv \
  "${REPO_ROOT}"/rtl/mem/*.sv \
  "${REPO_ROOT}"/rtl/top/*.sv

echo "Lint passed."
