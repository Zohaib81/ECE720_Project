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
#
# NOT `set -e` on the make itself: cocotb's make returns 0 even when a test
# FAILS its assertions (the failure is recorded as <failure> in results.xml).
# Relying on the exit code alone silently reports a broken test as passing, so
# each rung is checked three ways: build error, missing results, and <failure>.

set -uo pipefail
INT_DIR="$(cd "$(dirname "$0")/../integration" && pwd)"
cd "${INT_DIR}"

TESTS=(mmu nvu)

fail=0
for t in "${TESTS[@]}"; do
  echo "==================== integration: ${t} ===================="
  rm -f results.xml
  if ! make TEST="${t}"; then
    echo "BUILD/RUN ERROR: ${t}"
    fail=1
    continue
  fi
  if [ ! -f results.xml ]; then
    echo "NO RESULTS (simulator crashed?): ${t}"
    fail=1
    continue
  fi
  if grep -q '<failure' results.xml; then
    echo "INTEGRATION TEST FAILED: ${t}"
    fail=1
  fi
done

if [ "${fail}" -ne 0 ]; then
  echo "One or more integration tests FAILED."
  exit 1
fi

echo "INTEGRATION PASSED (mmu, nvu)"
