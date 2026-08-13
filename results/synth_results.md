# Synthesis results (course goal #4: area / frequency, no physical board)

Methodology: `synth/README.md`. Logs: `results/synth/`. Reproduce with
`./synth/run_synth.sh` (deps: `brew install yosys sv2v`).

Behavioral memories (MIB/MMEM/NMEM) are excluded from both rows below — they
synthesize to registers under yosys, which is not how BRAM maps on an FPGA.
Both rows are the **compute core only**.

| Module | Owner | NUM_PE / lanes | DSP48E1 | LUT | FF | Fmax | Status |
|---|---|---|---:|---:|---:|---|---|
| `mmu_pipeline` (MMU) | j782yang | 128 PE x 16 MAC = 2048 mults | 2,048 | 373,335 | 104,448 | not measured | yosys done; Vivado OOC pending |
| `vcu` (NVU) | zsaghir | — | — | — | — | — | `synth/yosys_nvu.ys` not yet in repo |

## MMU detail (yosys `synth_xilinx -family xc7`, `results/synth/synth_mmu_xilinx.log`)

```
DSP48E1   2,048
FDCE      104,448
CARRY4     31,744
MUXF7/F8   23,387 / 7,450
LUT1           67
LUT2      106,522
LUT3       68,691
LUT4      108,848
LUT5       12,210
LUT6       76,997
--------------------------------
LUT total 373,335
```

`DSP48E1 = 2,048` matches the paper's 128 PE x 16 MAC = 2,048-multiplier
configuration 1:1 — each 16x16 multiply in `mac.sv` maps to exactly one
DSP48E1.

## Caveats

- **yosys is not Vivado.** `synth_xilinx` emits explicit `IBUF`/`OBUF` for
  every top-level port and does not fold `INV` into LUTs the way Vivado's
  mapper does; a Vivado out-of-context run will report a materially lower
  LUT count for the same design.
- **No Fmax yet.** yosys performs no timing analysis. Comparing against the
  paper's 200 MHz Zynq Z-7100 target (Tables 5/6) needs a Vivado
  `report_timing` run on a lab machine.
- **Resource budget check still open.** 2,048 DSP48E1 is close to a single
  XC7Z100's DSP budget — worth confirming against the exact target part
  before citing this as "fits on one device" in the report.
- **NVU row is empty because the script doesn't exist in the repo yet**
  (`synth/yosys_nvu.ys` was zsaghir's Week 8 item — only the `npe_top.sv`
  wiring landed that week). Not something j782yang's files can produce.
