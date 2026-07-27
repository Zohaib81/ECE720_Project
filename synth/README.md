# `synth/` — Area & Frequency Estimates (course goal #4)

Two paths, no physical board required:

1. **Open-source (yosys)** — `yosys synth/yosys_mmu.ys` and `yosys synth/yosys_nvu.ys`
   give technology-mapped gate statistics for the compute cores. Good for
   relative comparisons (NVU vs MMU area share, like the paper's Table 5 shape).
2. **Vivado out-of-context** (lab machines): synthesize `mmu_pipeline` and `vcu`
   with `synth_design -mode out_of_context`, then `report_utilization` and
   `report_timing` give LUT/FF/DSP counts and Fmax to compare against the
   paper's 200 MHz on Zynq Z-7100 (Tables 5/6). The behavioral memories are
   excluded from synthesis (they model BRAM; map them with block-memory IP if
   a full-chip number is wanted).

Record results in `results/synth_results.md`: module, LUT, FF, DSP, Fmax,
paper Table 5/6 comparison, and the parameter set used (NUM_PE / LANES).
