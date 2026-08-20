# `synth/` — FPGA Resource Utilization

The current resource results are taken from **Vivado 2025.2 post-synthesis reports** targeting the **Xilinx XC7Z100 (`xc7z100iffg900-2L`)**, the Zynq-7100-class device used for comparison with the NPE paper.

The MMU and NVU are synthesized independently because they are useful module-level boundaries for resource analysis and the complete `npe_top` synthesis has not yet completed. These standalone results must **not** be added together and reported as full-NPE utilization; synthesis of the complete hierarchy can optimize and share logic differently.

## Vivado synthesis configuration

### NVU

- Top: `nvu_top`
- Vector width: `VRWIDTH = 512`
- Element width: `ELEM_W = 16`
- Vector lanes: `LANES = 32`
- Vector registers: `NUM_VREGS = 32`
- Three VCU datapaths
- 32 PWL lanes per VCU, 96 PWL units total
- PWL/microprogram files: `nvu_prog.hex`, `gelu.hex`, `exp.hex`, `rsqrt.hex`

### MMU

- Top: `mmu_top`
- `NUM_PE = 128` during synthesis (`SIM` is not defined)
- `MACS_PER_PE = 16`
- 2,048 logical multiply-accumulate lanes
- 16-bit MMU datapath

## Running the Vivado estimate

1. Add the RTL and required `.hex` initialization files to the Vivado project.
2. Select either `nvu_top` or `mmu_top` as the synthesis top.
3. Target `xc7z100iffg900-2L`.
4. Reset and run synthesis after changing the top or parameters.
5. Open the synthesized design and run **Report Utilization** (hierarchical reporting is recommended).
6. Record LUT, FF, BRAM, and DSP totals in `results/synth_results.md`.

These are **post-synthesis** numbers. No Fmax is reported yet because a successful post-route implementation/timing run has not been completed. Standalone module tops also expose wide internal buses as top-level ports, so normal implementation can fail on package I/O count even when synthesis succeeds.

## Current status

| Module | LUT | FF | BRAM | DSP | Status |
|---|---:|---:|---:|---:|---|
| NVU (`nvu_top`) | 112,399 | 16,836 | 0 | 311 | Vivado synthesis complete |
| MMU (`mmu_top`) | 143,105 | 6,491 | 0 | 1,811 | Vivado synthesis complete |
| Full NPE (`npe_top`) | — | — | — | — | synthesis not yet completed |

The zero-BRAM result should not be interpreted as the full accelerator requiring no block memory. The standalone MMU boundary does not include the complete MIB/MMEM memory system, the standalone NVU does not include NMEM, and the current multi-port VRF/PWL structures do not infer the same BRAM organization used by the paper.

## Paper comparison

The closest direct NVU reference is **Table 5, NVU-512** in the NPE paper. The paper reports 21,185 LUTs, 6,734 FFs, 16 DSP slices, and 16 BRAMs for the full NVU-512 components listed in that table.

The paper does **not** report the MMU as a standalone block. For context only, Table 6 reports 139,156 LUTs, 253,972 FFs, 2,003 DSP slices, and 510.5 BRAMs for the complete **16-bit NPE + NVU-512** configuration. This row is not a direct MMU-to-MMU comparison.

See `results/synth_results.md` for the detailed comparison and discussion of the discrepancies.

## Legacy Yosys flow

The repository may also contain Yosys synthesis scripts used for early area estimates. Those results are useful as a rough sanity check but are not the final numbers used in the report. Vivado is the primary source for the current FPGA utilization results because it targets the actual Xilinx device and maps DSP/LUT resources using the vendor toolchain.
