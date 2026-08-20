# NPE — an FPGA overlay processor for NLP, reproduced in RTL

**Team 15** · ECE 720, Machine Learning Hardware Systems

Akshit Khatgarh · Nola (Jiayue) Yang · Sean Hua · Guneet Matharu · Zohaib Saghir

A SystemVerilog implementation of the accelerator described in:

> H. Khan, A. Khan, Z. Khan, L. B. Huang, K. Wang, and L. He,
> *"NPE: An FPGA-based Overlay Processor for Natural Language Processing,"*
> FPGA '21. [arXiv:2104.06535](https://arxiv.org/abs/2104.06535)

**The claim we set out to reproduce:** that a single programmable overlay can
execute a BERT encoder — matrix multiplication in a dedicated unit, and *all*
the nonlinear functions sharing one microprogrammed vector unit and one
piecewise-linear approximation datapath — rather than needing bespoke hardware
per nonlinearity.

Final report: [`reports/final_report.pdf`](reports/final_report.pdf)

---

## Results at a glance

| | Result |
|---|---|
| Full BERT encoder layer on `npe_top` | **bit-exact** vs the software golden at seq-16 and seq-32 — 233 instructions, **1,463,261 cycles** at seq-16 |
| Regression, all four tiers | **PASS** — 73 software checks, 14/14 unit, integration, end-to-end |
| Measured vs analytical model | **1.078** at seq-16, **1.118** at seq-32 |
| Paper Figure 5 reproduction | mean deviation **−0.65 pp**, worst −1.92 pp |
| Paper Table 7 anchors (inferences/s, seq-64) | 73.86 vs paper 73.69 (16-bit); 135.52 vs 135.14 (8-bit) |
| NVU-512, Vivado post-synthesis | 112,399 LUT · 16,836 FF · 0 BRAM · 311 DSP |
| 16-bit MMU, Vivado post-synthesis | 143,105 LUT · 6,491 FF · 0 BRAM · 1,811 DSP |

Functional and performance results above come from RTL simulation and analytical
modelling. The NVU and MMU area numbers are **Vivado 2025.2 post-synthesis**
results targeting `xc7z100iffg900-2L`, with the NVU configured as a 512-bit,
32-lane design and the MMU at the paper-scale 128 PEs × 16 MACs/PE. The two
modules were synthesized independently; full-`npe_top` synthesis and physical
implementation were not completed, so there is no whole-chip utilization, Fmax,
or power measurement. RTL performance simulations still use 16 processing
elements, and all paper-scale performance figures come from the analytical model.
See [Scope](#scope) below.

---

## Repository contents

| Path | Contents |
|---|---|
| [`rtl/`](rtl/) | The accelerator. `mmu/` matrix-multiply unit and PE array · `nvu/` nonlinear vector unit, microprogram controller, PWL unit, register files · `mem/` ICU, MRU/MWU, on-chip memories, arbiter · `common/` shared package and handshake interface · `top/` `npe_top.sv` · `docs/` interface and microprogram specifications |
| [`sw/`](sw/) | `sim/` bit-accurate software model, PWL table generation, analytical performance model · `compiler/` ISA assembler, NVU micro-assembler, encoder program generator · `docs/` ISA specification |
| [`testing/`](testing/) | Four-tier verification. `sw/` golden-vs-mathematics checks · `unit/` 14 per-module tests · `integration/` MMU and NVU · `e2e/` full encoder · `scripts/` tier runners |
| [`results/`](results/) | Measured and modelled results, the figures used in the report, and the scripts that generate them |
| [`synth/`](synth/) | Area estimation flow (yosys / Vivado out-of-context) |
| [`reports/`](reports/) | Final report, progress reports, project plan, verification report |

Start with [`testing/README.md`](testing/README.md) for the verification
infrastructure and [`rtl/docs/`](rtl/docs/) for the interface contracts.

---

## Development environment

Developed and tested on **WSL2 Ubuntu under Windows 11**. That is the only
supported environment.

```bash
sudo apt-get install build-essential make verilator python3-venv python3-pip
python3 -m venv ~/cocotb-env
source ~/cocotb-env/bin/activate
pip install "cocotb==1.9.2" numpy pytest matplotlib
```

| Tool | Version used | Note |
|---|---|---|
| Verilator | 5.032 | end-to-end needs `--timing`, so 5.x is required |
| cocotb | **1.9.2 — pinned** | 2.x is not compatible with Python 3.14 |
| Python | 3.14 | |
| g++ | via `build-essential` | Verilator emits C++ and compiles it |

`gtkwave` is optional, for viewing `dump.vcd` waveforms.

Full detail, including known environment traps, is in
[`testing/README.md`](testing/README.md).

---

## Reproducing the reported results

Run everything from the repository root with the virtual environment active.

### The full regression — about 4 minutes

```bash
bash testing/scripts/run_all.sh
```

Runs all four tiers in order and prints a per-tier summary. Expected:

```
  sw           PASS
  unit         PASS
  integration  PASS
  e2e          PASS
ALL TIERS PASSED
```

This is the source of every correctness result in the report. Individual tiers:
`run_sw.sh`, `run_unit.sh`, `run_integration.sh`, `run_e2e.sh`.

### Regenerating the compiled artifacts

The integration and end-to-end tiers read a compiled program and memory image.
These are **committed**, so the regression runs from a clean checkout without a
build step. To regenerate, or to build a different sequence length:

```bash
cd sw
python3 compiler/microasm.py
python3 compiler/encoder_program.py --seq 16
```

Builds are deterministic — two builds are byte-identical, enforced by
`sw/sim/tests/test_compiler.py::test_build_is_deterministic`.

### Paper reproductions and result tables

```bash
python3 results/collect_results.py          # Figures 5 and 6, Table 7, measured vs model
python3 results/make_fig5_comparison.py     # the Figure 5 comparison chart
python3 results/make_report_figures.py      # the remaining report figures + LaTeX tables
```

Outputs land in [`results/`](results/) as CSV, Markdown, SVG, and (under
[`results/report_figs/`](results/report_figs/)) the report's comparison
figures as PDF/PNG: the Figure 6 reproduction (our model's inference-time
curves with the paper's Table-7-derived anchor marked), the Table 7
throughput comparison, and measured-vs-model cycles — plus paste-ready
LaTeX table snippets. `collect_results.py` recomputes every model-side
number from `sw/sim/perf_model.py` (geometry read from `sw/sim/config.py`,
which a guard test keeps mirrored against `rtl/common/npe_pkg.sv`);
`make_report_figures.py` recomputes the Table-7 anchors live the same way.
Every value attributed to the paper is transcribed from its published
figures and tables, and is marked as such where it appears. Measured cycle
counts come from `testing/e2e` runs (`results/cycles_seq.csv` records them:
seq-16 → 1,463,261 and seq-32 → 2,048,445, both bit-exact).

### Area estimation

The repository keeps the yosys flow for open-source area estimates:

```bash
./synth/run_synth.sh                        # needs yosys and sv2v
```

The reported final area numbers were obtained separately with **Vivado 2025.2**
post-synthesis runs targeting `xc7z100iffg900-2L`. `nvu_top` and `mmu_top` were
synthesized independently using the paper-scale configurations: a 512-bit NVU
with 32 16-bit lanes, and a 128-PE MMU with 16 MACs per PE. The measured results
are 112,399 LUT / 16,836 FF / 0 BRAM / 311 DSP for the NVU and 143,105 LUT /
6,491 FF / 0 BRAM / 1,811 DSP for the MMU. Full-`npe_top` synthesis was attempted
but did not complete in the available runtime, so no combined utilization or
post-implementation timing result is reported.

See [`synth/README.md`](synth/README.md). Results in
[`results/synth_results.md`](results/synth_results.md).

---

## Scope

**Implemented.** One full BERT encoder layer in RTL: ICU, MRU/MWU, MMU with its
PE array, on-chip memories, and the NVU — a 512-bit microprogrammed vector unit
covering softmax, GELU, layer normalization, vector operations and piecewise-linear
approximation. A custom ISA and compiler that generate the instruction stream and
NVU microprograms. Four-tier verification, bit-exact against a bit-accurate
software model.

**Not implemented, simplified, or out of scope.**

- Engines execute sequentially; the paper's inter-engine pipelining is not built.
- The encoder program is unrolled — no hardware loops or branches.
- External memory and scratchpads are simulation models, not DDR or banked BRAM.
- Simulated at **16 processing elements and sequence lengths 16 and 32**, not the
  paper's 128 PEs; every paper-scale figure comes from the analytical model, not RTL.
- The complete 12-layer BERT model, and the paper's published timing and power
  results, are not reproduced. Module-level Vivado synthesis was completed for
  `nvu_top` and `mmu_top` on `xc7z100iffg900-2L`, but full-`npe_top` synthesis and
  physical implementation were not completed. Reported area values are therefore
  standalone post-synthesis module utilization, not final whole-device results.
- Verification coverage is directed, not formal: no functional-coverage
  instrumentation and no constrained-random regression.

Known gaps are enumerated in
[`reports/verification_report.md`](reports/verification_report.md) §7.

---

## Continuous integration

`.gitlab-ci.yml` is present but **has never run successfully** — the project has
no dedicated GitLab runner, so pipelines have no machine to execute on. It was
configured early on the expectation that runner hardware would be available.

The regression is run locally instead. `run_all.sh` is the substitute, and it is
what every result in this repository was measured with.

---

## Contributions

| Member | Area |
|---|---|
| Akshit Khatgarh | Software model, compiler and ISA, PWL table generation, analytical performance model |
| Zohaib Saghir | NVU architecture, microprogram controller, PWL unit, top-level integration |
| Nola (Jiayue) Yang | MMU, PE array, memory subsystem, area estimation |
| Sean Hua | NVU compute sub-blocks, end-to-end bring-up, workload coordination |
| Guneet Matharu | Verification: the four-tier regression, golden-model equivalence, defect reporting |

Weekly progress and the milestone record are in
[`reports/progress_log.md`](reports/progress_log.md) and
[`reports/plan.md`](reports/plan.md).
