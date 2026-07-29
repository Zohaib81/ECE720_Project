#!/usr/bin/env bash
# =====================================================================
# File:        scripts/run_all.sh
# Owner:       guneet.matharu
# Purpose:     full regression rail: sw -> unit -> integration -> e2e in one
#              pass, with a per-tier PASS/FAIL summary
# Depends on:  scripts/run_sw.sh, run_unit.sh, run_integration.sh, run_e2e.sh
# Integration: CI + local; one-command verification status for the reports
# Tools:       verilator, cocotb, pytest
# =====================================================================
#
# Deliberately NOT `set -e`: every tier runs even if an earlier one fails, so a
# single invocation reports the full picture (e.g. "unit PASS / integration FAIL
# / e2e FAIL") instead of stopping at the first failure. Exits non-zero if any
# tier failed, so CI still gates correctly.

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

# `sw` runs first: it validates the golden model and the shipped tables against
# mathematics. Every tier below checks RTL *against* that golden, and both sides
# read the same .hex tables — so if the golden is wrong, their passes mean less
# than they appear to.
TIERS=(sw unit integration e2e)

fail=0
declare -A status
for tier in "${TIERS[@]}"; do
    echo "###################### TIER: ${tier} ######################"
    if bash "${HERE}/run_${tier}.sh"; then
        status[$tier]="PASS"
    else
        status[$tier]="FAIL"
        fail=1
    fi
done

echo "==================== REGRESSION SUMMARY ===================="
for tier in "${TIERS[@]}"; do
    printf "  %-12s %s\n" "$tier" "${status[$tier]}"
done

if [ "$fail" -ne 0 ]; then
    echo "REGRESSION FAILED"
    exit 1
fi

echo "ALL TIERS PASSED"
