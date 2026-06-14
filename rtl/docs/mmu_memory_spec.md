# MMU and Memory-Control Fabric Specification

Owner: j782yang

This is the Week 1 draft specification for the matrix multiply unit (MMU)
and memory-control fabric. It is based on the NPE paper, primarily Figure 3,
Section 5.1 through Section 5.4, and the NMEM/LSU portions of Section 6.3
and Section 6.4. NPE reuses several ideas from OPU [24], especially the MMU.

## Scope

The j782yang RTL scope is:

- `rtl/mmu/mac.sv`
- `rtl/mmu/adder_tree.sv`
- `rtl/mmu/pe.sv`
- `rtl/mmu/mmu_pipeline.sv`
- `rtl/mmu/mmu_top.sv`
- `rtl/mem/mru.sv`
- `rtl/mem/mwu.sv`
- `rtl/mem/mib.sv`
- `rtl/mem/mmem.sv`
- `rtl/mem/nmem.sv`
- `rtl/mem/data_permute.sv`
- `rtl/mem/arbiter.sv`
- `rtl/mem/icu.sv`
- `rtl/mem/ext_mem_model.sv`


## Paper Requirements

The NPE accelerator contains five top-level modules: ICU, MRU, MWU, MMU,
and NVU. The ICU dispatches instructions to the functional units. Data moves
between units through memory buffers.

The Figure 3 data path is:

1. MRU reads from external memory and writes operands into MIB.
2. MMU reads operands from MIB.
3. MMU writes matrix multiply outputs and intermediate values into MMEM.
4. NVU reads MMEM through its LSU for nonlinear/vector work.
5. NVU writes results either back to MIB for later matrix multiplies or to
   NMEM for later external writeback.
6. MWU reads final results from NMEM and writes them to external memory.

The paper explicitly pipelines MRU, MWU, MMU, and NVU operation to hide
off-chip memory latency and allow concurrent execution. The RTL should
therefore use latency-insensitive valid/ready boundaries when the shared
interface package is available.

## ISA Dependency

`sw/docs/isa_spec.md` is the source of truth for instruction encoding,
opcodes, memory ids, dtype codes, and MATMUL flags. This document does not
duplicate those fields. For the RTL, the relevant routes are:

- `LOAD` is issued to MRU.
- `STORE` is issued to MWU.
- `MATMUL` is issued to MMU.
- NVU opcodes are forwarded to the NVU/MPC, while the memory fabric still
  supports their MMEM, MIB, and NMEM accesses through the LSU boundary.

The MMU command consumes the ISA-provided source/destination memories, element
base addresses, dimensions, dtype, flags, and `imm` field. The MMU output is
stored in MMEM as 16-bit fixed-point data.

If a MATMUL command names a source outside MIB, the MMU front end will follow
the shared interface contract once that contract is provided. This document
does not define the shared staging policy.

## MMU Microarchitecture

The paper defines five MMU computation stages:

1. Data selection: load the needed operands from MIB and rearrange them for
   the PE array.
2. Inner product: each PE computes an inner product using multiple MAC lanes.
3. Adder tree reduction: MAC lane results are reduced inside a PE, then PE
   outputs may be reduced again depending on the matrix shape.
4. Accumulation: partial inner-product results accumulate across tiled K
   dimensions.
5. Quantization: accumulated results are quantized before storage in MMEM.

The paper's full configuration is 128 PEs, with 16 MAC units per PE, for
2048 multipliers. The RTL should keep these as parameters:

- `NUM_PE`, default paper value 128.
- `MACS_PER_PE`, default paper value 16.
- `MMU_DATA_WIDTH`, 16 for the primary implementation.
- `MMU_OUT_WIDTH`, 16 because MMU outputs are stored in MMEM as 16-bit
  fixed-point values in both the 8-bit and 16-bit matrix multiply variants.
- `ACC_WIDTH`, wide enough for intermediate products and tiled accumulation;
  exact value follows the shared fixed-point convention.

The primary course implementation should target the 16-bit MMU first. The
8-bit packed DSP mode is a secondary configuration. The paper states that
the 8-bit version decomposes each DSP slice into two 8-bit multipliers with
one input in common, doubling multiply throughput relative to the 16-bit
path on the same DSP count. That optimization should not block the 16-bit
simulation path.

## MMU Module Plan

`mac.sv`

- Performs one signed or unsigned multiply-accumulate lane, as determined by
  the shared numeric format.
- Supports parameterized input width and accumulator width.
- Initial implementation target: a single-cycle or simple registered MAC with
  explicit accumulator width.

`adder_tree.sv`

- Reduces `MACS_PER_PE` lane outputs.
- Uses a balanced tree so the depth scales as `log2(MACS_PER_PE)`.
- Keeps internal width explicit to avoid silent overflow before the pipeline
  quantization stage.

`pe.sv`

- Instantiates `MACS_PER_PE` MAC lanes plus one local adder tree.
- Produces one PE partial sum per issue cycle.
- Initial implementation target: one PE computes a 16-element inner product
  from 16 MAC lanes.

`mmu_pipeline.sv`

- Implements the five paper stages as a parameterized pipeline.
- Accepts ISA-derived MATMUL commands from `mmu_top`: `src0/src1/dst`
  memory ids, element base addresses, `dim_M`, `dim_N`, `dim_K`, `dtype`,
  `flags`, and `imm`.
- Maintains accumulation state until the K tile sequence for an output element
  is complete. `ACC_EN` selects accumulate versus overwrite behavior.
- Implements `TRANSPOSE_B` in the address generator/data-selection stage.
- Implements `SCALE_EN` after accumulation and before 16-bit MMEM writeback.
- Applies rounding/saturation rules defined by the software fixed-point model
  before writing 16-bit values to MMEM.

`mmu_top.sv`

- Wraps the pipeline and exposes control/status plus MIB/MMEM access.
- Allows reduced `NUM_PE` during simulation while preserving the paper
  configuration for performance-model comparisons.
- Owns MMU-level backpressure: when MMEM cannot accept a write, the pipeline
  must stall without dropping accumulated results.

## Week 2 Constraints

This section records the j782yang-owned contract for the Week 2 MMU deliverables:
the compute primitives (`mac.sv`, `adder_tree.sv`, `pe.sv`) and the provisional
MMU wrapper (`mmu_top.sv`).

The compute primitives import the shared `npe_pkg.sv` for their datatypes and
sizes, so they stay bit-exact against the software MMU model and do not hardcode
widths. `mmu_top.sv` is still a provisional skeleton with explicit `valid/ready`
ports and local parameters until `handshake_if.sv` and `rtl/docs/interfaces.md`
are frozen; its ports and the status payload below should be reconciled with the
shared contract at that point.

### Datapath types and sizes

The primitives take these from `npe_pkg.sv` (not local parameters):

- `MACS_PER_PE` is 16: one PE consumes a 16-element dot-product chunk per cycle.
- `ELEM_W` is 16: activation/weight operand width (Q8.8). The MAC product is
  `2*ELEM_W` wide (Q16.16).
- `ACC_W` is 48: the PE/MAC accumulator width (Q16.16 data), wide enough that
  K-chunk accumulation cannot overflow before quantization.

`mmu_top.sv` additionally uses, as local parameters until `npe_pkg.sv` is frozen:
`NUM_PE` (128, paper config; reducible for simulation), `MMEM_WIDTH` (16, since
MMU results land in MMEM as 16-bit fixed point), `ADDR_WIDTH` (30, per
`sw/docs/isa_spec.md`), and `INST_WIDTH` (256, the 8 x 32-bit ISA word).

### MAC constraints

- 16-bit signed two's-complement operands in v1. The paper's 8-bit packed-DSP
  mode (two 8-bit multiplies per slice) is a later parameter extension; the
  interface already carries full-width operands.
- `prod` is the combinational product `a*b` (width `2*ELEM_W`, Q16.16). It is
  exposed so the PE can feed the adder tree directly.
- `acc` is a registered running sum (`ACC_W`): `clr` zeroes it to start a new
  dot product, `en` adds `prod` on that cycle. The PE does not use the MAC's own
  `acc` (it accumulates after the tree); `acc` exists for the standalone
  `test_mac` unit test.

### Adder tree constraints

- Combinational and balanced, built as explicit `$clog2(N)` reduction stages.
- Reduces `N` signed inputs (`vin[N]`) into one signed `sum`.
- The output width grows by `$clog2(N)` over the input width
  (`OW = IW + $clog2(N)`) so the reduction cannot overflow. No rounding or
  saturation here; those belong to the MMU quantization stage.

### PE constraints

- One PE = `K = MACS_PER_PE` MAC products -> adder tree -> K-chunk accumulator.
- Each `en` cycle consumes one 16-element chunk (`a[K]`, `b[K]`) and accumulates
  `acc += sum_i a[i]*b[i]` in the `ACC_W` accumulator.
- `clr`, asserted with the first chunk of an output element, starts a new
  accumulation.
- The MAC instances are used only for their combinational `prod` outputs; the
  per-PE accumulation lives in `pe.sv`, not in the MACs.
- The PE output is a partial sum over the chunks it is fed. Assembling the full
  matmul (the row / column-block / K-tile loop nest and the quantization stage)
  is a Week 3 `mmu_pipeline.sv` responsibility.

### MMU top provisional interface

Until `handshake_if.sv` is finalized, `mmu_top.sv` uses explicit
`valid/ready/data/addr/last` ports for the following boundaries:

- ICU to MMU command: `cmd_*`.
- MIB to MMU input beat: `mib_*`.
- MMU to MMEM write beat: `mmem_*`.
- MMU completion/status: `done_*`.

The command data is interpreted according to `sw/docs/isa_spec.md`, with W0 in
`cmd_data_i[31:0]`, W1 in `cmd_data_i[63:32]`, and so on. If the assembler or
ICU chooses the opposite word order, ICU/MMU decode must be updated together.

For Week 2, `mmu_top.sv` only checks that the command opcode is `MATMUL` and
that `dst.mem == MMEM`. Invalid commands complete with `error_o` and no MMEM
write. A valid command waits for one MIB beat, forwards the low `MMEM_WIDTH`
bits as placeholder write data, and holds the MMEM write valid until
`mmem_ready_i`.

The draft `done_data_o` status format is:

- bit 18: command error.
- bit 17: command parity, for debug only.
- bit 16: MIB beat parity, for debug only.
- bits 15:10: opcode.
- bits 9:8: dtype.
- bits 7:0: flags.

This status format is provisional and should move to `interfaces.md` if other
blocks consume it.

## Memory and Control Fabric Plan

`mru.sv`

- Simulation memory read unit.
- Implements ISA `LOAD`.
- Reads blocks from `ext_mem_model.sv` when `src0.mem == EXT`.
- Writes tiles to `MIB` or `NMEM` according to `dst.mem`.
- Uses `dim_M x dim_K` elements; `dim_N` is ignored by LOAD.
- Uses `dtype` as the moved element width.
- Later integration target: overlap reads with active MMU/NVU work.

`mwu.sv`

- Simulation memory write unit.
- Implements ISA `STORE`.
- Reads final tensors from `MMEM` or `NMEM` according to `src0.mem`.
- Writes to `ext_mem_model.sv` when `dst.mem == EXT`.
- Uses `dim_M x dim_N` elements; `dim_K` is ignored by STORE.
- Uses `dtype` as the moved element width.
- Uses a dedicated NMEM read path as described in the paper.

`mib.sv`

- MMU input buffer.
- Receives writes from MRU and from the NVU LSU path.
- Serves read requests from the MMU data-selection stage.
- Keeps element-indexed addressing consistent with ISA addresses.
- Needs enough logical banking or staging to feed `NUM_PE * MACS_PER_PE`
  operands per active MMU cycle in the scaled simulation configuration.

`mmem.sv`

- MMU scratchpad memory.
- Receives 16-bit fixed-point writes from the MMU quantization stage.
- Provides data to the NVU LSU for nonlinear operations.
- May be named as a MATMUL source by ISA v1; source access follows the shared
  memory-interface contract.
- Also stores intermediate MMU values when the tiling schedule requires it.

`nmem.sv`

- NVU scratchpad memory.
- Implemented as multiple banks of single-port memories, matching Section 6.3.
- Supports full-vector loads and stores in one cycle for the selected
  `VRWIDTH` configuration.
- Exposes a dedicated MWU read path and an NVU LSU access path.
- May be named as a MATMUL source by ISA v1; source access follows the shared
  memory-interface contract.

`arbiter.sv`

- Arbitrates NMEM access between NVU and MWU.
- Provides request/grant hooks for the NVU LSU side and the MWU side.
- Final priority and backpressure behavior follows the shared LSU/MWU
  interface contract.

`data_permute.sv`

- Implements the NMEM permutation support required for strided and indexed
  accesses in Section 6.3 and Section 6.4.
- First version should support contiguous and fixed-stride accesses.
- Indexed access follows the LSU command format once it is available.

`icu.sv`

- Dispatches high-level instructions to MRU, MWU, MMU, and NVU/MPC.
- Decodes the ISA v1 format from `sw/docs/isa_spec.md`.
- Routes `LOAD` to MRU, `STORE` to MWU, `MATMUL` to MMU, NVU opcodes to
  MPC, and handles `NOP`/`HALT` locally.
- Checks or asserts basic memory-id invariants:
  `LOAD`: `EXT -> MIB/NMEM`;
  `STORE`: `MMEM/NMEM -> EXT`;
  `MATMUL`: `dst.mem == MMEM`.
- For MATMUL, forwards `BIAS_EN`, `TRANSPOSE_B`, `SCALE_EN`, `ACC_EN`, and
  `imm` without reinterpretation.
- Maintains coarse-grain sequencing dependencies, for example:
  MIB load complete before MMU start, MMEM write complete before NVU read,
  and NMEM result ready before MWU writeback.

`ext_mem_model.sv`

- Simulation external memory model.
- Models addressable storage, not real DDR timing.
- Optional latency injection can be added later; the initial model should be
  deterministic.
