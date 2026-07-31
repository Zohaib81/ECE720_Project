# Testing & Verification

**Owner:** guneet.matharu

Everything under `testing/` is RTL verification infrastructure: cocotb testbenches driven by Verilator, checked **bit-exact** against the software golden models in `sw/sim/`.

> **DRAFT — verify against a cold clone.** Written from a working environment, so it
> records what is *known* to be needed, not necessarily everything. Anything marked
> **[VERIFY]** has not yet been confirmed from a fresh checkout. Please correct rather
> than assume.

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

| Requirement | Version validated | Notes |
|---|---|---|
| OS | WSL2 Ubuntu (on Windows 11) | Native Linux should work; not yet confirmed **[VERIFY]** |
| Python | 3.14 | |
| Verilator | 5.032 (2025-01-01) | `sudo apt-get install verilator` |
| cocotb | **1.9.2 — pinned** | 2.x is **not** compatible with Python 3.14 |
| numpy | any recent | |
| pytest | any recent | software tier only |

```bash
sudo apt-get install verilator
python3 -m venv ~/cocotb-env
source ~/cocotb-env/bin/activate
pip install "cocotb==1.9.2" numpy pytest
```

The virtual environment must be **active** for every tier except `sw`, which only needs Python + numpy + pytest.

**[VERIFY]** minimum versions for numpy/pytest, and whether Verilator older than 5.032 works.

### Repository path must not contain a space

Verilator fails on paths containing spaces. The unit Makefile works around this by placing build output in `$HOME/cocotb_sim_build/`, and the integration Makefile uses relative paths. Cloning into a space-free path avoids the issue entirely.

**[VERIFY]** whether a clone under a path *with* a space now passes end to end.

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

**[VERIFY]** whether the committed `sw/compiler/build/` artifacts are byte-identical to freshly generated ones — and if not, which is authoritative.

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
- `chain` — **[VERIFY]** exists as a target; current status unconfirmed

### `e2e` — full encoder

Not wired. `run_e2e.sh` exits non-zero rather than report coverage that does not exist. Bring-up is owned by sean.hua, `run_e2e.sh` by zsaghir, and the accuracy sign-off against `golden.npz` by verification.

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

## 8. Cold-clone checklist

Confirm from a fresh clone, in a **new shell with no virtualenv active**:

- [ ] Clone, follow §2 exactly, `run_all.sh` reaches the expected summary
- [ ] Every dependency in §2 is complete — no `ModuleNotFoundError`
- [ ] `rm -rf ~/cocotb_sim_build` first, so nothing reuses an existing build
- [ ] `sw` tier passes with only Python + numpy + pytest, no Verilator
- [ ] `sw/compiler/build/` regenerates and matches what is committed
- [ ] Clone into a path containing a space — record what breaks
- [ ] Record wall-clock runtime per tier
- [ ] No untracked files left behind after a full run (the `pwl` target copies
      `.hex` tables into `testing/unit/` — confirm these are gitignored)
