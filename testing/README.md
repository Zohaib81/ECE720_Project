# Testing & Verification

**Owner:** guneet.matharu

Everything under `testing/` is RTL verification infrastructure: cocotb testbenches driven by Verilator, checked **bit-exact** against the software golden models in `sw/sim/`.

> Everything below was measured on the environment described in §2. Where a claim
> has **not** been tested, it says so explicitly rather than being left implied.
> A reproducibility run from a clean checkout on a second machine was not
> performed — see §9.

---

## 1. Quick start

```bash
bash testing/scripts/run_all.sh     # from the repository root
```

Runs all four tiers and prints a per-tier PASS/FAIL summary. Exits non-zero if any tier fails.

Expected on a healthy tree:

```
  sw           PASS
  unit         PASS
  integration  PASS
  e2e          PASS
ALL TIERS PASSED
```

**Runtime** — roughly 4 minutes warm, 6 on a cold build:

| Tier | Warm | Notes |
|---|---|---|
| `sw` | ~11 s | no simulator |
| `unit` | ~40 s | 14 targets |
| `integration` | ~5 s | |
| `e2e` | **~170 s** | 1.46 M cycles; add 1–2 min the first time Verilator builds it |

The e2e test prints a progress line every 250,000 cycles, so a long silence is
a hang rather than slow going.

---

## 2. Prerequisites

Developed and tested on **WSL2 Ubuntu under Windows 11**. That is the only supported environment.

| Requirement | Version used | Why it is needed |
|---|---|---|
| WSL2 Ubuntu | — | the tested environment |
| Python | 3.14 | testbench language; needs `python3-venv` and `python3-pip` |
| **C++ toolchain** | `build-essential` (g++) | **Verilator emits C++ and compiles it** — without this, nothing builds |
| GNU Make | any recent | every tier is driven by a Makefile |
| Verilator | 5.032 (2025-01-01) | the simulator; e2e needs `--timing`, so 5.x with coroutine support |
| cocotb | **1.9.2 — pinned** | 2.x is **not** compatible with Python 3.14 |
| numpy | any recent | golden-model arrays and comparison |
| pytest | any recent | software tier only |
| gtkwave | any recent | *optional* — only to open `dump.vcd` waveforms |

```bash
sudo apt-get install build-essential make verilator python3-venv python3-pip
python3 -m venv ~/cocotb-env
source ~/cocotb-env/bin/activate
pip install "cocotb==1.9.2" numpy pytest
```

`build-essential` is easy to overlook: Verilator does not simulate directly, it
translates SystemVerilog into C++ and then invokes the compiler, so a missing
`g++` fails partway through a build rather than at startup.

The virtual environment must be **active** for every tier except `sw`, which
needs only Python, numpy and pytest — no simulator and no C++ toolchain.

Minimum versions for numpy, pytest and Make were not determined; any recent
release is expected to work. Verilator releases older than 5.032 have not been
tried.

### Repository paths containing a space

Make splits unquoted paths on whitespace, so an absolute path such as `.../ECE720 Project/team-15` reaches Verilator as two broken tokens. **All four Makefiles therefore use relative paths**, and build output goes to `$HOME/cocotb_sim_build/` — outside the repository, so the C++ build never sees a spaced path either.

This is not theoretical: the reference environment *is* a clone under `ECE720 Project`, and all four tiers pass there. The e2e Makefile originally used `$(abspath ../..)` and failed for exactly this reason; it was changed to match the other tiers. If you add a Makefile, use relative paths.

---

## 3. Prerequisite artifacts

The integration `nvu` target loads a compiled microprogram, so `sw/` must be built **before** running integration or e2e:

```bash
cd sw
python3 compiler/microasm.py
python3 compiler/encoder_program.py --seq 16
cd ..
```

Produces `sw/compiler/build/`: `program.hex`, `ext_mem.hex`, `nvu_prog.hex`, `golden.npz`, `manifest.json`.

The PWL tables (`sw/sim/tables/*.hex`) are committed and consumed directly.

These artifacts are **committed**, so the tests run from a clean checkout without a build step. Regenerating them is safe: builds are deterministic, and `sw/sim/tests/test_compiler.py::test_build_is_deterministic` enforces that two builds are byte-identical. Regenerate at a different sequence length (`--seq 32`) and the artifacts change accordingly — the e2e test reads whatever is in `sw/compiler/build/`, so switching lengths means regenerating, not passing a flag to the test.

---

## 4. Layout

```
testing/
├── sw/            software-model checks (no simulator)
├── unit/          per-module cocotb tests + flat wrappers
├── integration/   multi-module tests through the real memory fabric
├── e2e/           full-encoder run (not wired)
├── common/        golden_compare.py, handshake.py
└── scripts/       per-tier runners + run_all.sh
```

---

## 5. Tiers

### `sw` — software model vs mathematics

```bash
bash testing/scripts/run_sw.sh
```

73 checks: akhatgar's `sw/sim/tests` suite (67) plus `testing/sw/test_table_artifacts.py` (6).

Runs **first**, and the ordering is deliberate. Every other tier compares RTL against the golden, and both sides read the same `.hex` approximation tables — so no RTL test can detect a table-quality defect; they agree bit-exactly on a wrong value. This tier is what makes an accuracy claim mean more than "RTL matches golden."

### `unit` — 14 targets

```bash
bash testing/scripts/run_unit.sh          # all
cd testing/unit && make TEST=pwl          # one
```

`alu` `reduce` `mult` `shift` `adder_tree` `mac` `pe` `pwl` `requant` `vcu` `vrf` `srf` `scu` `permute`

Two targets use flat wrappers (`tb_pwl.sv`, `tb_vcu.sv`) because their DUTs expose ports through SystemVerilog `interface` instances, which VPI cannot reach into.

### `integration` — MMU and NVU

```bash
bash testing/scripts/run_integration.sh
cd testing/integration && make TEST=nvu
```

- `mmu` — matmul through the real MIB → MMU → MMEM fabric, all four flag paths
- `nvu` — all six NVU functions through real microprograms

A `chain` target (one `MATMUL → SOFTMAX` through `npe_top`) was declared but its test was never written, so it could never run; it has been removed rather than left as dead configuration. There is consequently no top-level rung between per-unit integration and the full 1.46-million-cycle encoder run.

### `e2e` — full encoder

```bash
bash testing/scripts/run_e2e.sh
cd testing/e2e && make
```

Runs the compiled encoder on `npe_top` until `HALT`, then compares both output
tensors against `golden.npz` element by element. `run_e2e.sh` checks the five
required artifacts by name before building, so a missing one gives a useful
message instead of a `$readmemh` failure during elaboration.

Measured at seq-16: 233 instructions, 1,463,261 cycles, `X1` and `X3` both
16 × 768 and bit-exact. The harness (`tb_npe_top.sv`, `test_encoder.py`) is
sean.hua's; the runner wiring and the accuracy sign-off are verification's.

---

## 6. Conventions worth knowing

**cocotb's `make` returns 0 even when a test fails its assertions.** Failures are recorded as `<failure>` in `results.xml`. Every runner therefore checks three things: build error, missing `results.xml`, and `<failure>` in the results. Relying on the exit code alone silently reports broken tests as passing — this happened, and the fix is why the runners look the way they do.

**Build output lives outside the repository**, at `$HOME/cocotb_sim_build/<target>/`, one directory per target so binaries are never reused across tests. If a build behaves strangely after compile flags change, clear it:

```bash
rm -rf ~/cocotb_sim_build
```

**Waveform tracing is off by default for integration.** `--trace-structs` over the large memory arrays makes runs appear to hang. Unit targets trace to `dump.vcd` (open with gtkwave).

**Test dimensions are derived from the DUT**, not hardcoded — e.g. `len(dut.mmem_poke_data)`. `npe_pkg` sim sizing changes over time (`NUM_PE_SIM` moved 8 → 16), and hardcoded widths break silently rather than loudly.

---

## 7. Results and known gaps

See [`reports/verification_report.md`](../reports/verification_report.md) for tier-by-tier coverage, the defect ledger, known gaps, and the accuracy statement.

---

## 8. Continuous integration

`.gitlab-ci.yml` defines lint, unit and integration stages. **It has never run
successfully**: the project has no dedicated GitLab runner, so pipelines have no
machine to execute on, and the configuration specifies no container image or
dependency installation — a generic runner would lack Verilator and cocotb in any
case.

CI was set up early on the expectation that runner hardware would be available.
It was not, so the regression is run locally instead: `run_all.sh` is the
substitute, and it is what every result in `reports/verification_report.md` was
measured with.

Two known defects in the configuration, left documented rather than fixed since
the pipeline cannot run either way: the stage named `integration` invokes
`run_e2e.sh` rather than `run_integration.sh`, and it carries a stale
`allow_failure: true`. The `sw` tier is not represented at all.

---

## 9. What has not been verified about this document

Everything above was measured on one machine, in the environment of §2. The
following were **not** done and should not be assumed:

- **A clean-clone run on a second machine.** The dependency list in §2 reflects
  what this environment has, not necessarily the minimum set. A missing
  transitive dependency would not have been noticed.
- **Any environment other than WSL2 Ubuntu**, which is the only one supported.
- **Verilator or cocotb versions other than those pinned in §2.** cocotb 1.9.2 is
  a hard pin: 2.x is incompatible with Python 3.14.

Confirmed by evidence rather than assumption: builds are deterministic
(`test_build_is_deterministic`), a repository path containing a space works
(this one does), and the artefacts in `sw/compiler/build/` are committed so no
build step is required before testing.
