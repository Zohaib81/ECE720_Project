#!/usr/bin/env bash
# =====================================================================
# File:   synth/run_synth.sh     Owner: j782yang
# Purpose: reproducible MMU synthesis — flatten the SystemVerilog with sv2v,
#          then run both yosys flows and archive the logs under results/synth/.
# Usage:   ./synth/run_synth.sh          (from the repo root or anywhere)
# Deps:    brew install yosys sv2v
# =====================================================================
set -euo pipefail

cd "$(dirname "$0")/.."

for tool in sv2v yosys; do
    command -v "$tool" >/dev/null 2>&1 || {
        echo "error: $tool not found (brew install yosys sv2v)" >&2
        exit 1
    }
done

mkdir -p synth/build results/synth

# yosys's native Verilog frontend does not support SystemVerilog package
# imports; sv2v flattens npe_pkg into plain Verilog first. The RTL itself is
# read unmodified — no synthesis-only edits to any source file.
echo "==> sv2v: flattening MMU compute core"
sv2v rtl/common/npe_pkg.sv \
     rtl/mmu/mac.sv \
     rtl/mmu/adder_tree.sv \
     rtl/mmu/pe.sv \
     rtl/mmu/mmu_pipeline.sv \
     > synth/build/mmu_flat.v

echo "==> yosys: generic gate-level statistics"
yosys synth/yosys_mmu.ys > results/synth/synth_mmu.log 2>&1
tail -n 25 results/synth/synth_mmu.log

echo "==> yosys: Xilinx 7-series FPGA utilization"
yosys synth/yosys_mmu_xilinx.ys > synth/build/mmu_xilinx_full.log 2>&1
# The full synth_xilinx transcript is ~18 MB of per-pass abc/iopadmap output;
# only the closing statistics are archived. The full log stays in synth/build/
# (gitignored) for anyone who needs to inspect an individual pass.
awk '/^3\. Printing statistics\./,0' synth/build/mmu_xilinx_full.log \
    > results/synth/synth_mmu_xilinx.log
tail -n 25 results/synth/synth_mmu_xilinx.log

echo
echo "==> logs archived:"
echo "    results/synth/synth_mmu.log"
echo "    results/synth/synth_mmu_xilinx.log"
