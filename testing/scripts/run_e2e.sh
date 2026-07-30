#!/usr/bin/env bash
# =====================================================================
# File:        scripts/run_e2e.sh
# Owner:       zsaghir            // e2e wiring: guneet.matharu
# Purpose:     entry point: run the full BERT encoder end-to-end on npe_top
#              and check it bit-exact against the software golden
# Depends on:  testing/e2e/ (tb_npe_top.sv, test_encoder.py, Makefile),
#              sw/compiler/build/{program,ext_mem,nvu_prog}.hex, golden.npz,
#              manifest.json
# Integration: CI + local; final tier in run_all.sh
# Tools:       verilator, cocotb
# =====================================================================
#
# NOT `set -e` on the make: cocotb's make returns 0 even when a test FAILS its
# assertions (the failure is recorded as <failure> in results.xml). The rung is
# therefore checked three ways — build error, missing results, and <failure> —
# the same as run_integration.sh.
#
# This tier is SLOW: ~1.5M cycles, roughly 3 minutes wall-clock, against the
# seconds taken by every tier before it. That is expected, not a hang.

set -uo pipefail
E2E_DIR="$(cd "$(dirname "$0")/../e2e" && pwd)"
BUILD_DIR="$(cd "$(dirname "$0")/../../sw/compiler/build" 2>/dev/null && pwd)" || BUILD_DIR=""

echo "==================== e2e: full encoder ===================="

# Fail with a useful message rather than a $readmemh error deep in elaboration.
if [ -z "${BUILD_DIR}" ]; then
  echo "MISSING: sw/compiler/build — generate it first:"
  echo "  cd sw && python3 compiler/microasm.py && python3 compiler/encoder_program.py --seq 16"
  exit 1
fi
for f in program.hex ext_mem.hex nvu_prog.hex golden.npz manifest.json; do
  if [ ! -f "${BUILD_DIR}/${f}" ]; then
    echo "MISSING ARTIFACT: sw/compiler/build/${f} — regenerate with:"
    echo "  cd sw && python3 compiler/microasm.py && python3 compiler/encoder_program.py --seq 16"
    exit 1
  fi
done

cd "${E2E_DIR}"

rm -f results.xml
if ! make; then
  echo "BUILD/RUN ERROR: e2e encoder"
  exit 1
fi
if [ ! -f results.xml ]; then
  echo "NO RESULTS (simulator crashed?): e2e encoder"
  exit 1
fi
if grep -q '<failure' results.xml; then
  echo "E2E TEST FAILED: encoder output does not match golden"
  exit 1
fi

echo "E2E PASSED (full encoder bit-exact vs golden)"
