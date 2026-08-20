# Synthesis results (course goal #4: FPGA resource utilization)

The current results are **Vivado 2025.2 post-synthesis utilization reports** targeting `xc7z100iffg900-2L`. The NVU and MMU were synthesized independently. Full `npe_top` synthesis has not yet completed, so the two module-level results are not added together or reported as whole-accelerator utilization.

## Configuration

| Module | Synthesis top | Configuration |
|---|---|---|
| NVU | `nvu_top` | `VRWIDTH=512`, `ELEM_W=16`, `LANES=32`, 32 vector registers, 3 VCUs, 96 total PWL units |
| MMU | `mmu_top` | `NUM_PE=128`, `MACS_PER_PE=16`, 2,048 logical MAC lanes, 16-bit datapath |

During Vivado synthesis `SIM` is not defined, so the MMU uses the paper-scale `NUM_PE=128` value rather than the reduced simulation value.

## Vivado post-synthesis results

| Module | LUT | FF | BRAM | DSP | Fmax | Status |
|---|---:|---:|---:|---:|---|---|
| NVU (`nvu_top`) | 112,399 | 16,836 | 0 | 311 | not measured | synthesis complete |
| MMU (`mmu_top`) | 143,105 | 6,491 | 0 | 1,811 | not measured | synthesis complete |
| Full NPE (`npe_top`) | — | — | — | — | — | synthesis not yet completed |

## Comparison with the NPE paper

### NVU-512

The current NVU uses a 512-bit vector width with 32 16-bit lanes, so the closest paper configuration is **NVU-512** from Table 5.

| NVU-512 | LUT | FF | BRAM | DSP |
|---|---:|---:|---:|---:|
| Our Vivado synthesis | 112,399 | 16,836 | 0 | 311 |
| NPE paper, Table 5 | 21,185 | 6,734 | 16 | 16 |
| Ratio (ours / paper) | 5.30x | 2.50x | — | 19.44x |

The NVU discrepancy is mainly architectural. The current RTL implements three separate VCU datapaths, each with 32 PWL lanes, giving **96 PWL units**. Each PWL unit contains nonlinear table-selection/segment logic and arithmetic for GELU, EXP, and RSQRT. This direct replication makes the design easy to control and verify, but it duplicates substantially more nonlinear hardware than the resource-shared organization reflected by the paper's results. The multi-port VRF is also expressed directly in RTL rather than using the paper's BRAM duplication/time-sharing organization, which contributes additional LUT/register cost and prevents the same BRAM mapping.

The reported 0 BRAM does not mean the paper's memory structures were reproduced without memory. `nvu_top` does not include NMEM, and the current VRF/PWL structures are not inferred as the same BRAM organization used by the paper. Some storage is therefore mapped into logic/register resources instead.

### MMU

The MMU uses the same high-level paper geometry of **128 PEs x 16 MACs/PE = 2,048 logical MAC lanes**. However, the paper does not publish a standalone MMU row, so there is no exact MMU-to-MMU reference.

For context, Table 6 of the paper reports the following for the **complete 16-bit NPE with NVU-512**:

| Configuration | LUT | FF | BRAM | DSP |
|---|---:|---:|---:|---:|
| Our standalone MMU | 143,105 | 6,491 | 0 | 1,811 |
| Paper complete 16-bit NPE + NVU-512 | 139,156 | 253,972 | 510.5 | 2,003 |

This comparison is only a reference because the paper row includes the MMU, NVU, memories, and the rest of the accelerator. Even so, the standalone MMU already uses slightly more LUTs than the paper's entire reported configuration. This indicates that the current MMU maps more of its arithmetic, accumulation, reduction, or steering logic into LUT fabric than the paper implementation. Its 1,811 DSP count is lower than the paper's 2,003-DSP whole-NPE result, so some operations that might otherwise map to dedicated DSP resources are likely being implemented in general logic or optimized differently by Vivado.

The standalone MMU also reports 0 BRAM because the complete MIB/MMEM memory system is outside this synthesis boundary. Therefore its FF/BRAM counts should not be compared directly against the complete-NPE Table 6 values.

## Interpretation and limitations

These results show that the RTL is functionally complete enough to synthesize at paper-scale module parameters, but it is not yet area-equivalent to the optimized architecture reported in the paper. The largest gap is the NVU, where replicated PWL and VCU hardware greatly increases LUT and DSP use. The MMU also has a high LUT cost despite matching the paper's 128-PE geometry.

The full accelerator utilization is still unknown. The standalone NVU and MMU counts must **not** be summed and treated as `npe_top` utilization because independent synthesis does not capture whole-design optimization, shared logic, or the complete memory hierarchy. A completed `npe_top` synthesis is required before reporting a final whole-device utilization figure.

## Timing

No Fmax result is reported yet. These are post-synthesis utilization numbers only. A valid comparison with the paper's 200 MHz target requires implementation and post-route timing analysis on a synthesisable top-level configuration.
