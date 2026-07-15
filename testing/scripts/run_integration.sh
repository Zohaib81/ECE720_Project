#!/usr/bin/env bash
# =====================================================================
# File:        scripts/run_integration.sh
# Owner:       guneet.matharu
# Purpose:     entry point: run the integration-tier tests (MMU, NVU) in
#              dependency order
# Depends on:  testing/integration/Makefile (cocotb + verilator)
# Integration: CI + local
# Tools:       verilator, cocotb
# =====================================================================
set -e
cd "$(dirname "$0")/../integration"
for t in mmu nvu; do
  echo "==================== integration: ${t} ===================="
  make TEST="${t}"
done
echo "INTEGRATION PASSED (mmu, nvu)"
