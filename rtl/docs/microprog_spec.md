<!--
File: docs/microprog_spec.md
Owner: zsaghir
Purpose: current NVU microprogram format, bundle encodings, iteration rules,
         and per-function routines
Depends on: rtl/common/npe_pkg.sv, sw/docs/isa_spec.md, sw/compiler/microasm.py
Integration: rtl/nvu/mpc.sv loads nvu_prog.hex; rtl/nvu/nvu_top.sv retires
             decoded bundles through LSU, VCU0/1/2, SCU, VRF/SRF, and PWL units
Tested by: NVU integration and encoder end-to-end Cocotb tests
Tools: Verilator, Cocotb
-->

# Microprogram Format Specification

This document defines the current contract between the micro-assembler,
Microprogram Controller (MPC), and NVU datapath. High-level NVU ISA operations
such as GELU, SOFTMAX, LAYERNORM, VADD, and COPY are dispatched by the ICU.
The MPC selects the corresponding microprogram from `nvu_prog.hex`, performs
tensor/row/chunk iteration, decodes each VLIW bundle, and presents it to
`nvu_top.sv` for retirement.

---

## 1. Machine Model

### 1.1 The VLIW Bundle

One microprogram bundle contains five slots:

```text
bundle = { LSU_SLOT | VCU_SLOT_0 | VCU_SLOT_1 | VCU_SLOT_2 | SCU_SLOT }
```

The encoded width is:

```text
LSU  = 12 bits
VCU0 = 32 bits
VCU1 = 32 bits
VCU2 = 32 bits
SCU  = 24 bits
----------------
Total = 132 payload bits
```

The remaining bits are used for bundle-level control/padding, and the complete
bundle is stored as **5 × 32-bit words = 160 bits**.

The format retains three VCU slots so a microprogram can express the paper's
multi-operation VLIW organization. In the **current RTL**, however,
`nvu_top.sv` retires the slots in dependency-safe order:

```text
LOAD -> VCU0 -> VCU1 -> VCU2 -> SCU -> STORE
```

Therefore the current design is microprogram/VLIW encoded but does not execute
all five slots concurrently. This serialization is intentional: it allows a
single bundle to contain dependent operations, for example subtract → EXP →
store, without requiring explicit inter-slot forwarding.

A zero-valued slot is a NOP.

### 1.2 Register File Model

| File | Width | Depth | Current implementation |
|---|---:|---:|---|
| VRF | `VRWIDTH = 512` bits | 32 registers | 8 logical combinational reads, 4 synchronous writes |
| SRF | `SREG_W = 64` bits | 16 registers | replicated read copies in `nvu_top`, common write |

A 512-bit vector contains:

```text
LANES = VRWIDTH / ELEM_W = 512 / 16 = 32 lanes
```

VRF register fields are 5 bits. SRF indices are 4 bits.

The VCU may use an SRF operand as a scalar broadcast across all 32 vector lanes.
VCU reductions write scalar results to the SRF. A scalar `VNONLINEAR` operation
uses the PWL datapath on a scalar source and returns the result to the SRF.

### 1.3 Execution Model

The current MPC has five control states:

```text
IDLE -> INIT -> ISSUE -> WAIT -> DONE
```

- `IDLE`: wait for an ICU NVU command.
- `INIT`: initialize per-row SRF state for softmax or layer normalization.
- `ISSUE`: present one decoded bundle.
- `WAIT`: wait until `nvu_top` retires that bundle.
- `DONE`: pulse `mpc_done`, then return to `IDLE`.

The MPC does more than increment `uPC`. It also owns the iteration required to
apply short microprogram bodies across complete tensors:

- **GELU, VADD, COPY:** iterate over
  `ceil(M*N/LANES)` flat vector chunks.
- **SOFTMAX, LAYERNORM:** iterate row by row, with
  `ceil(N/LANES)` vector chunks per row.
- A 32-bit lane mask suppresses inactive lanes in the final partial chunk.
- `elem_offset` addresses the current tensor chunk.
- `param_offset` addresses the current gamma/beta chunk in layer normalization.

Each high-level opcode starts at a fixed dispatch uPC and runs until its HALT
bundle is reached after all required iterations.

---

## 2. Bundle Slot Encodings

### 2.1 LSU Slot

The LSU slot is 12 bits.

| Field | Bits | Meaning |
|---|---:|---|
| `valid` | 1 | LSU request is present |
| `load` | 1 | load memory → VRF |
| `store` | 1 | store VRF → memory |
| `mem_sel` | 2 | default memory ID |
| `vrf_reg` | 5 | VRF source/destination register |
| `rsvd` | 2 | reserved |

The assembler also places a **3-bit address-region selector** in bundle-level
W0 bits `[22:20]`:

| Region | Encoding | Address source in `nvu_top` |
|---|---:|---|
| `@s0` | 0 | ISA source-0 memory/base + `elem_offset` |
| `@s1` | 1 | ISA source-1 memory/base + `elem_offset` |
| `@dst` | 2 | ISA destination memory/base + `elem_offset` |
| `@prm` | 3 | NMEM at `imm + param_offset` (layernorm gamma) |
| `@prm2` | 4 | NMEM at `imm + dim_n + param_offset` (layernorm beta) |

The region selector can override the memory encoded in the LSU slot because
the ISA command supplies the actual source/destination memory IDs.

Current data routes are:

```text
Loads : MMEM -> VRF
        NMEM -> VRF
        MIB  -> VRF   (handled directly by nvu_top)

Stores: VRF -> MIB
        VRF -> NMEM
```

Only contiguous vector accesses are used in the current v1 design.

### 2.2 VCU Slots

All three VCU slots use the same 32-bit format.

| Field | Bits | Meaning |
|---|---:|---|
| `valid` | 1 | execute the slot |
| `vcu_op` | 4 | operation code |
| `dtype` | 2 | encoded datatype; current VCU datapath is 16-bit and does not forward this field |
| `vs0` | 5 | source register 0 |
| `vs1` | 5 | source register 1 / scalar register index |
| `vd` | 5 | vector or scalar destination |
| `imm` | 6 | shift amount, PWL function select, or permute control |
| `scalar` | 1 | scalar-source/broadcast flag; for scalar `VNONLINEAR`, source and destination are scalar |
| `rsvd` | 3 | reserved |

VCU operation codes:

| Code | Mnemonic | Current semantics |
|---|---|---|
| `0x0` | `NOP` | no operation |
| `0x1` | `VADD` | lane-wise saturated add |
| `0x2` | `VSUB` | lane-wise saturated subtract |
| `0x3` | `VMIN` | lane-wise minimum |
| `0x4` | `VMAX` | lane-wise maximum |
| `0x5` | `VCMP` | lane-wise `vs0 >= vs1`, result 0/1 |
| `0x6` | `VMUL` | lane-wise/scalar-broadcast multiply, round/shift by `imm`, saturate to 16-bit |
| `0x7` | `VSHIFT` | arithmetic right shift by `imm` |
| `0x8` | `VREDSUM` | reduce active vector lanes to SRF scalar |
| `0x9` | `VREDMAX` | max-reduce active vector lanes to SRF scalar |
| `0xA` | `VPERMUTE` | rotate/reverse according to `imm` |
| `0xB` | `VNONLINEAR` | PWL GELU/EXP/RSQRT selected by `imm[1:0]` |

`VNONLINEAR` selects:

```text
0 = GELU
1 = EXP
2 = RSQRT
```

For a vector nonlinear operation, one VCU drives a 512-bit PWL request that is
split into 32 independent 16-bit PWL lanes. The current NVU has three VCU
instances, so it instantiates 96 PWL lanes in total.

### 2.3 SCU Slot

The SCU slot is 24 bits.

| Field | Bits | Meaning |
|---|---:|---|
| `valid` | 1 | start scalar operation |
| `scu_op` | 2 | `SDIV=0`, `SMUL=1`, `SADD=2` |
| `ss0` | 4 | SRF source A |
| `ss1` | 4 | SRF source B |
| `sd` | 4 | SRF destination |
| `shamt` | 6 | scaling shift for `SMUL` |
| `rsvd` | 3 | reserved |

Current scalar operations:

- `SDIV Sd Sa`: computes the fixed-point reciprocal `(1 << 23) / Sa` using a
  24-cycle restoring divider.
- `SMUL Sd Sa Sb sh=k`: signed scalar multiply, round/shift by `k`, then
  saturate to 64 bits.
- `SADD Sd Sa Sb`: signed scalar addition.

#### Softmax scalar-max special case

The microprogram source keeps the historical line:

```text
SADD S1 S0 S1
```

at softmax uPC 18. For this **one bundle only**, `mpc.sv` asserts
`special_smax`, and `nvu_top.sv` writes:

```text
S1 = max(S0, S1)
```

instead of invoking the normal SCU add operation. This is how the current RTL
accumulates the row maximum across multiple 32-element chunks even though the
SCU opcode set has no general-purpose `SMAX` encoding.

---

## 3. Bundle Word Layout

The 160-bit bundle is stored as five 32-bit words.

```text
word  bits       field
----  ---------  ----------------------------------------------------------
W0    [31]       HALT
      [30:24]    reserved
      [23]       SKIP_IF_NO_RESIDUAL
      [22:20]    LSU address region (@s0/@s1/@dst/@prm/@prm2)
      [19:8]     LSU_SLOT[11:0]
      [7:0]      SCU_SLOT[23:16]

W1    [31:16]    SCU_SLOT[15:0]
      [15:0]     VCU_SLOT_0[31:16]

W2    [31:16]    VCU_SLOT_0[15:0]
      [15:0]     VCU_SLOT_1[31:16]

W3    [31:16]    VCU_SLOT_1[15:0]
      [15:0]     VCU_SLOT_2[31:16]

W4    [31:16]    unused / zero
      [15:0]     VCU_SLOT_2[15:0]
```

The MPC fetches the bundle at:

```text
word_base = uPC * 5
prog_mem[word_base + 0 ... word_base + 4]
```

### Bundle-Level Flags

`microasm.py` currently defines:

| Flag | Location | Meaning |
|---|---|---|
| `HALT` | `W0[31]` | end of this microprogram |
| `?res` / `SKIP_IF_NO_RESIDUAL` | `W0[23]` | skip bundle when ISA `RESIDUAL_EN=0` |
| LSU region | `W0[22:20]` | choose the ISA address region used by the LSU |

---

## 4. Per-Function Microprograms

The tables below describe the current `.mprog` sources and the MPC loop
boundaries. `C = ceil(N/LANES)` for row-wise operations, and
`T = ceil(M*N/LANES)` for flat tensor operations.

Notation:

- `Vn` = VRF register `n`
- `Sn` = SRF register `n`
- `-` = NOP slot
- `@s0`, `@s1`, `@dst`, `@prm`, `@prm2` select the address regions above
- `LANES = 32`

### 4.1 GELU

ISA-level intent:

```text
GELU dst = gelu(src0), M x N
```

Dispatch begins at uPC 0. The body at uPC 0–1 repeats `T` times; uPC 2 is HALT.

| uPC | LSU | VCU0 | VCU1 | VCU2 | SCU | MPC behavior |
|---:|---|---|---|---|---|---|
| 0 | `LD MMEM V0 @s0` | - | - | - | - | load current 32-lane chunk |
| 1 | `ST NMEM V1 @dst` | `VNONLINEAR V1 V0 fn=GELU` | - | - | - | PWL GELU, then store |
| 2 | HALT | | | | | reached after all `T` chunks |

The current encoder uses MMEM as the GELU source and NMEM as the destination.

### 4.2 SOFTMAX

ISA-level intent:

```text
SOFTMAX dst = softmax(src0), row-wise over N
```

Softmax is processed one row at a time. Before each row, the MPC initializes:

```text
S1  = most-negative signed 64-bit value   // running row max
S3  = 0                                   // running exp sum
S15 = N                                   // row length
```

#### Phase 1 — row maximum, uPC 16–18, repeat `C` times

| uPC | LSU | VCU0 | VCU1 | VCU2 | SCU | Comment |
|---:|---|---|---|---|---|---|
| 16 | `LD MMEM V0 @s0` | - | - | - | - | load row chunk |
| 17 | - | `VREDMAX S0 V0` | - | - | - | maximum of active lanes |
| 18 | - | - | - | - | `SADD S1 S0 S1` | intercepted as `S1=max(S0,S1)` |

#### Phase 2 — subtract max, EXP, accumulate sum, uPC 19–22, repeat `C` times

| uPC | LSU | VCU0 | VCU1 | VCU2 | SCU | Comment |
|---:|---|---|---|---|---|---|
| 19 | `LD MMEM V0 @s0` | - | - | - | - | reload row chunk |
| 20 | `ST NMEM V2 @s1` | `VSUB V1 V0 S1` | `VNONLINEAR V2 V1 fn=EXP` | - | - | subtract row max, approximate exp, stage to scratch |
| 21 | - | `VREDSUM S2 V2` | - | - | - | partial exponential sum |
| 22 | - | - | - | - | `SADD S3 S2 S3` | update running sum |

`src1` is the NMEM scratch tile used to store the exponential values.

#### Phase 3 — reciprocal, uPC 23, once per row

| uPC | LSU | VCU0 | VCU1 | VCU2 | SCU | Comment |
|---:|---|---|---|---|---|---|
| 23 | - | - | - | - | `SDIV S4 S3` | `S4 = (1<<23)/sum`; 24-cycle divider |

#### Phase 4 — normalize and store, uPC 24–25, repeat `C` times

| uPC | LSU | VCU0 | VCU1 | VCU2 | SCU | Comment |
|---:|---|---|---|---|---|---|
| 24 | `LD NMEM V2 @s1` | - | - | - | - | reload staged exponentials |
| 25 | `ST NMEM V3 @dst` | `VMUL V3 V2 S4 sh=15` | - | - | - | multiply by reciprocal and store |

After uPC 25, the MPC either starts the next row at uPC 16 (with fresh scalar
initialization) or advances to HALT at uPC 26.

### 4.3 LAYERNORM

ISA-level intent:

```text
LAYERNORM dst = layernorm(src0 [+ residual]) * gamma + beta
```

Layer normalization is processed row by row. Before each row, the MPC
initializes:

```text
S1  = 0          // running sum
S5  = 0          // running variance sum
S15 = N          // row length
S7  = LN_EPS_Q   // epsilon
```

`?res` bundles execute only when ISA flag `RESIDUAL_EN` is set.

Gamma and beta are stored in NMEM as two consecutive vectors:

```text
@prm  = imm + param_offset
@prm2 = imm + dim_n + param_offset
```

#### Phase 1 — optional residual, stage input, accumulate mean sum, uPC 32–36, repeat `C` times

| uPC | LSU | VCU0 | VCU1 | VCU2 | SCU | Comment |
|---:|---|---|---|---|---|---|
| 32 | `LD MMEM V0 @s0` | - | - | - | - | load source chunk |
| 33 | `?res LD NMEM V1 @s1` | - | - | - | - | optional residual load |
| 34 | `?res -` | `VADD V0 V0 V1` | - | - | - | optional fused residual |
| 35 | `ST NMEM V0 @dst` | `VREDSUM S0 V0` | - | - | - | stage row data and reduce partial sum |
| 36 | - | - | - | - | `SADD S1 S0 S1` | accumulate row sum |

#### Phase 2 — mean, uPC 37–38, once per row

| uPC | LSU | VCU0 | VCU1 | VCU2 | SCU | Comment |
|---:|---|---|---|---|---|---|
| 37 | - | - | - | - | `SDIV S2 S15` | reciprocal of `N` in Q23 |
| 38 | - | - | - | - | `SMUL S3 S1 S2 sh=23` | mean = sum / N |

#### Phase 3 — variance sum, uPC 39–42, repeat `C` times

| uPC | LSU | VCU0 | VCU1 | VCU2 | SCU | Comment |
|---:|---|---|---|---|---|---|
| 39 | `LD NMEM V0 @dst` | - | - | - | - | reload staged row data |
| 40 | - | `VSUB V1 V0 S3` | - | - | - | deviation from mean |
| 41 | - | `VMUL V2 V1 V1 sh=8` | `VREDSUM S4 V2` | - | - | square deviation and reduce |
| 42 | - | - | - | - | `SADD S5 S4 S5` | accumulate variance sum |

#### Phase 4 — variance, epsilon, RSQRT, uPC 43–45, once per row

| uPC | LSU | VCU0 | VCU1 | VCU2 | SCU | Comment |
|---:|---|---|---|---|---|---|
| 43 | - | - | - | - | `SMUL S6 S5 S2 sh=23` | variance = variance_sum / N |
| 44 | - | - | - | - | `SADD S6 S6 S7` | add epsilon |
| 45 | - | `VNONLINEAR S8 S6 fn=RSQRT` | - | - | - | scalar reciprocal square root |

#### Phase 5 — normalize, gamma/beta, store, uPC 46–49, repeat `C` times

| uPC | LSU | VCU0 | VCU1 | VCU2 | SCU | Comment |
|---:|---|---|---|---|---|---|
| 46 | `LD NMEM V0 @dst` | - | - | - | - | reload staged row data |
| 47 | `LD NMEM V3 @prm` | `VSUB V1 V0 S3` | - | - | - | subtract mean, load gamma |
| 48 | `LD NMEM V4 @prm2` | `VMUL V2 V1 S8 sh=8` | `VMUL V5 V2 V3 sh=8` | - | - | normalize and apply gamma, load beta |
| 49 | `ST NMEM V6 @dst` | `VADD V6 V5 V4` | - | - | - | add beta and store |

After uPC 49, the MPC either starts the next row at uPC 32 or advances to
HALT at uPC 50.

### 4.4 VADD

ISA-level intent:

```text
VADD dst = src0 + src1
```

uPC 64–66 repeats `T` times; uPC 67 is HALT.

| uPC | LSU | VCU0 | VCU1 | VCU2 | SCU | Comment |
|---:|---|---|---|---|---|---|
| 64 | `LD MMEM V0 @s0` | - | - | - | - | load source 0 |
| 65 | `LD NMEM V1 @s1` | - | - | - | - | load source 1 |
| 66 | `ST NMEM V2 @dst` | `VADD V2 V0 V1` | - | - | - | add and store |
| 67 | HALT | | | | | reached after all chunks |

### 4.5 COPY

COPY provides lossless staging from an MMEM source back into MIB so a previous
matrix/NVU result can feed a later MMU operation.

uPC 80–81 repeats `T` times; uPC 82 is HALT.

| uPC | LSU | VCU0 | VCU1 | VCU2 | SCU | Comment |
|---:|---|---|---|---|---|---|
| 80 | `LD MMEM V0 @s0` | - | - | - | - | load source vector |
| 81 | `ST MIB V0 @dst` | - | - | - | - | store to MIB |
| 82 | HALT | | | | | reached after all chunks |

---

## 5. MPC Dispatch Table

The fixed dispatch table must match `microasm.py`.

| ISA opcode | `opcode_e` | Starting uPC |
|---|---:|---:|
| `OP_GELU` | `6'h20` | 0 |
| `OP_SOFTMAX` | `6'h21` | 16 |
| `OP_LAYERNORM` | `6'h22` | 32 |
| `OP_VADD` | `6'h23` | 64 |
| `OP_COPY` | `6'h24` | 80 |

The reserved spacing leaves room for each routine and matches the assembler's
`DISPATCH` dictionary.

---

## 6. PWL Table Contract

`VNONLINEAR` ultimately selects one of three coefficient files:

```text
gelu.hex
exp.hex
rsqrt.hex
```

Each `pwl_unit` uses the current 97-word, 16-bit layout:

```text
word 0      : nseg
words 1-32  : kx[0:31]
words 33-64 : kv[0:31]
words 65-96 : slope[0:31]
```

The storage provides 32 knot/value/slope entries. Because `nseg` line segments
require `nseg + 1` knots, the current evaluator clamps the active segment count
to the range 1–31.

The active function is selected by `fn_sel`. Runtime evaluation:

1. clamps the input to the active knot range;
2. finds the highest active segment whose lower knot is `<= x`;
3. computes `delta * slope`;
4. arithmetic-right-shifts by `FRAC`;
5. adds the segment nodal value;
6. saturates the result to signed 16-bit.

At the upper knot, the hardware returns the final nodal value exactly instead
of extrapolating the final interior segment.

The current NVU instantiates one PWL unit per 16-bit lane for each of the three
VCUs:

```text
3 VCUs × 32 lanes = 96 PWL units
```

Each PWL instance contains the three function tables and selects the active
table at runtime.
