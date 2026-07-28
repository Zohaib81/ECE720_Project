#!/usr/bin/env bash
# =====================================================================
# File:        scripts/run_unit.sh
# Owner:       zsaghir            // unit-test wiring: guneet.matharu
# Purpose:     entry point: run all NVU + MMU sub-block unit tests
# Depends on:  testing/unit/Makefile (cocotb + verilator)
# Integration: CI + local
# Tools:       verilator, cocotb
# =====================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
UNIT_DIR="${REPO_ROOT}/testing/unit"

# every TEST target defined in testing/unit/Makefile
TESTS=(alu reduce mult shift adder_tree mac pe pwl requant vcu vrf srf scu permute)

cd "${UNIT_DIR}"

fail=0
for t in "${TESTS[@]}"; do
  echo "==================== unit: ${t} ===================="
  rm -f results.xml
  # a build/elaboration failure makes `make` return non-zero; a test
  # assertion failure is recorded as <failure> in results.xml -> check both.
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
    echo "UNIT TEST FAILED: ${t}"
    fail=1
  fi
done

if [ "${fail}" -ne 0 ]; then
  echo "One or more unit tests FAILED."
  exit 1
fi

echo "All unit tests passed."
