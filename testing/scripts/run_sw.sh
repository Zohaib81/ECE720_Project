#!/usr/bin/env bash
# =====================================================================
# File:        scripts/run_sw.sh
# Owner:       guneet.matharu
# Purpose:     entry point: software-model checks — the golden and the shipped
#              tables validated against mathematics (no simulator)
# Depends on:  sw/sim/tests/ (akhatgar), testing/sw/ (verification), pytest
# Integration: CI + local; first tier in run_all.sh
# Tools:       python3, pytest, numpy
# =====================================================================
#
# A distinct tier from `unit`: the RTL tiers verify RTL against the software
# golden, and both sides read the same .hex tables — so no RTL test can see a
# table-quality defect. This tier is what lets an accuracy claim mean more than
# "the RTL matches the golden". It runs in seconds and needs no simulator, so it
# goes first: if the golden itself is wrong, the RTL results below mean little.
#
# NOT `set -e` on the runs themselves: both suites execute even if the first
# fails, so one invocation reports the full picture.

set -uo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

fail=0

echo "==================== sw: golden model suite ===================="
# Tests self-insert sys.path relative to sw/sim; invoke as their header documents.
if ! (cd "${REPO_ROOT}/sw" && python3 -m pytest sim/tests -q); then
  echo "GOLDEN MODEL SUITE FAILED"
  fail=1
fi

echo "==================== sw: shipped table artifacts ===================="
if ! (cd "${REPO_ROOT}" && python3 -m pytest testing/sw -q); then
  echo "TABLE ARTIFACT CHECK FAILED"
  fail=1
fi

if [ "${fail}" -ne 0 ]; then
  echo "One or more software-model checks FAILED."
  exit 1
fi

echo "SW CHECKS PASSED (golden model suite + shipped table artifacts)"
