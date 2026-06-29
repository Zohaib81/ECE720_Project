<!--
File: docs/microprog_spec.md
Owner: zsaghir
Purpose: microprogram file format — VLIW bundle layout, micro-op encodings,
         and per-function microprogram listings for GELU, softmax, layernorm.
Depends on: npe_pkg.sv, isa_spec.md
Integration: MPC reads microprog memory; fields drive lsu.sv, vcu.sv, scu.sv
             directly each cycle. pwl_unit.sv reads fn_sel from the VCU nonlinear
             slot. Tables exported by gen_knot_tables.py are the PWL coefficient
             source.
Tested by:   testing/unit/test_mpc.py (MPC sequencing); NVU integration tests
Tools:       verilator, cocotb
-->

# Microprogram Format Specification

This document is the contract between the MPC (`mpc.sv`) and the
three functional units it controls (`lsu.sv`, `vcu.sv`, `scu.sv`). If any unit's
control interface changes, this document and `mpc.sv` change in the same MR. This document expands on `isa_spec.md` by defining a sequence of microprogram instructions for execution of GELU, softmax, and layernorm non-linear functions.

---

## 1. Machine model

### 1.1 The VLIW bundle

One VLIW bundle is dispatched by the MPC every cycle. The VCU can execute up to three operations concurrently, and as many as five instructions per cycle. It contains **five slots**, one per functional unit that can be active that cycle:

```
bundle = { LSU_SLOT | VCU_SLOT_0 | VCU_SLOT_1 | VCU_SLOT_2 | SCU_SLOT }
```

If a micro-instruction does not require a slot, that slot may be a **NOP** (all fields zero). The MPC dispatches the bundle to all units simultaneously; each unit acts on its slot independently.

### 1.2 Register file model

| File | Width | Depth | Addressed by |
|------|-------|-------|--------------|
| VRF (vector register file) | `VRWIDTH` = 512 bits | 32 registers | `vd`, `vs0`, `vs1` fields (5-bit) |
| SRF (scalar register file) | `SREG_W` = 64 bits | 16 registers | `sd`, `ss0`, `ss1` fields (4-bit) |

VRF registers are read/written by the LSU (memory transfers) and the VCU (arithmetic). SRF registers are read/written by the SCU and by VCU reduction results.

### 1.3 Execution model

- Bundles execute **in order** — bundle N+1 does not start until bundle N
  completes. The MPC increments its microprogram counter (uPC) each cycle.
- The SCU is multi-cycle for `SDIV` (24 cycles). While `SCU_SLOT.busy` is
  asserted the MPC **stalls** — it holds the current uPC and re-issues NOP
  bundles to the VCU/LSU until `SCU_SLOT.done` pulses, then advances uPC.
- Each NVU ISA instruction (GELU, SOFTMAX, LAYERNORM, VADD) maps to a
  fixed microprogram. The MPC loads the starting uPC for the opcode
  from a small dispatch table and runs until it sees a `HALT` bundle.

---

## 2. Bundle slot encodings

### 2.1 LSU slot

Controls `lsu.sv` directly. Fields map to `lsu.sv` ports:

| Field | Bits | Maps to | Meaning |
|-------|------|---------|---------|
| `valid` | 1 | `req_valid` | assert a load or store request this cycle |
| `load` | 1 | `req_load` | this is a load (memory → VRF) |
| `store` | 1 | `req_store` | this is a store (VRF → memory) |
| `mem_sel` | 2 | `mem_sel` (`mem_id_e`) | target memory: `MEM_MMEM`/`MEM_NMEM`/`MEM_MIB` |
| `vrf_reg` | 5 | — | VRF register index to load into / store from |
| `rsvd` | 2 | — | reserved, set 0 |

Total: **12 bits**.

Valid combinations (`load`/`store` are mutually exclusive):

| `load` | `store` | `mem_sel` | Operation |
|--------|---------|-----------|-----------|
| 1 | 0 | `MEM_MMEM` | MMEM → VRF[vrf_reg] |
| 1 | 0 | `MEM_NMEM` | NMEM → VRF[vrf_reg] |
| 0 | 1 | `MEM_MIB` | VRF[vrf_reg] → MIB |
| 0 | 1 | `MEM_NMEM` | VRF[vrf_reg] → NMEM |
| 0 | 0 | — | NOP (valid=0) |

Setting both `load=1` and `store=1` is illegal; `lsu.sv` consumes the request
immediately and asserts `req_ready` without effect (per the LSU's invalid-request
handler).

### 2.2 VCU slot (three identical slots: VCU_SLOT_0/1/2)

Controls one operation lane of `vcu.sv`. All three slots have the same encoding:

| Field | Bits | Meaning |
|-------|------|---------|
| `valid` | 1 | execute this slot this cycle |
| `vcu_op` | 4 | operation (see table below) |
| `dtype` | 2 | `dtype_e`: INT8/INT16/INT32/INT64 |
| `vs0` | 5 | source register 0 (VRF index) |
| `vs1` | 5 | source register 1 (VRF index, or SRF index for scalar ops) |
| `vd` | 5 | destination register (VRF index, or SRF for reductions) |
| `imm` | 6 | immediate: shift amount (VSHIFT), or fn_sel (VNONLINEAR) |
| `rsvd` | 4 | reserved, set 0 |

Total: **32 bits** per VCU slot.

VCU operation codes (`vcu_op`):

| Code | Mnemonic | Semantics | Notes |
|------|----------|-----------|-------|
| `0x0` | `NOP` | no operation | |
| `0x1` | `VADD` | `vd = vs0 + vs1` | element-wise |
| `0x2` | `VSUB` | `vd = vs0 - vs1` | element-wise |
| `0x3` | `VMIN` | `vd = min(vs0, vs1)` | element-wise |
| `0x4` | `VMAX` | `vd = max(vs0, vs1)` | element-wise |
| `0x5` | `VCMP` | `vd = (vs0 >= vs1) ? 1 : 0` | element-wise, result is mask |
| `0x6` | `VMUL` | `vd = vs0 * vs1` (scaled) | full-precision multiply |
| `0x7` | `VSHIFT` | `vd = vs0 >>> imm` | arithmetic right shift by `imm` |
| `0x8` | `VREDSUM` | `SRF[vd] = sum(vs0)` | reduce vector to scalar |
| `0x9` | `VREDMAX` | `SRF[vd] = max(vs0)` | reduce vector to scalar |
| `0xA` | `VPERMUTE` | `vd = permute(vs0, vs1)` | vs1 holds indices |
| `0xB` | `VNONLINEAR` | `vd = pwl(vs0, fn_sel=imm[1:0])` | imm[1:0] = `nlin_fns_e` |

`VNONLINEAR` drives `fn_sel` on the `pwl_unit` array with `imm[1:0]`
(`PWL_GELU=0`, `PWL_EXP=1`, `PWL_RSQRT=2`).

### 2.3 SCU slot

Controls `scu.sv` directly. Fields map to `scu.sv` ports:

| Field | Bits | Maps to | Meaning |
|-------|------|---------|---------|
| `valid` | 1 | `start` | start a new SCU operation this cycle |
| `scu_op` | 2 | `op` | `SDIV=0`, `SMUL=1`, `SADD=2` |
| `ss0` | 4 | `a` | SRF source register 0 |
| `ss1` | 4 | `b` | SRF source register 1 |
| `sd` | 4 | — | SRF destination register |
| `shamt` | 6 | `shamt` | shift amount for SMUL scaling |
| `rsvd` | 3 | — | reserved, set 0 |

Total: **24 bits** per SCU slot.

---

## 3. Bundle word layout (storage format)

Each bundle is stored as **4 × 32-bit words** in microprogram memory:

```
word  bits       field
----  ---------  -----
W0    [31:20]    rsvd (12)
      [19:8]     LSU_SLOT (12)
      [7:0]      SCU_SLOT[23:16] (high 8 bits of SCU)
W1    [31:16]    SCU_SLOT[15:0]  (low 16 bits of SCU)
      [15:0]     VCU_SLOT_0[31:16]
W2    [31:16]    VCU_SLOT_0[15:0]
      [15:0]     VCU_SLOT_1[31:16]
W3    [31:16]    VCU_SLOT_1[15:0]
      [15:0]     VCU_SLOT_2[31:16]
W4    [15:0]     VCU_SLOT_2[15:0]
```

> One bundle = 5 × 32-bit words = 160 bits. The MPC reads 5 consecutive words
> from microprogram memory starting at `uPC * 5`.

---

## 4. Per-function microprograms

These are the microprogram listings for each NVU ISA opcode. Register
assignments use symbolic names; the assembler resolves them to VRF/SRF indices.

Notation:
- `V[n]` = VRF register n
- `S[n]` = SRF register n
- `—` = NOP slot (valid=0, all fields 0)
- dims `M×N` come from the ISA instruction's `dim_M`/`dim_N` fields, passed
  to the MPC by the ICU alongside the opcode.

### 4.1 GELU

ISA: `GELU NMEM[dst] = MMEM[src]   M×N`

GELU(x) ≈ PWL(x) using the `gelu.hex` coefficient table. One pass through
the PWL unit per element. The MPC iterates over `M×N / LANES` vector loads
(where `LANES = VRWIDTH / ELEM_W = 32`).

**Per-iteration bundle sequence** (repeated `ceil(M*N/LANES)` times):

| uPC | LSU slot | VCU_0 slot | VCU_1/2 | SCU slot | Comment |
|-----|----------|------------|---------|----------|---------|
| 0 | LOAD MMEM→V[0] | — | — | — | load input vector from MMEM |
| 1 | STORE V[1]→NMEM | VNONLINEAR V[0]→V[1] fn=GELU | — | — | PWL approx + store result |

The LSU address advances by `VRWIDTH/8` bytes each iteration (handled by the
MPC's address counter).

### 4.2 SOFTMAX

ISA: `SOFTMAX NMEM[dst] = MMEM[src]   M×N`

softmax(x_j) = exp(x_j - max(x)) / Σ exp(x_i - max(x_i))

Step 1 — find row max (one `VREDMAX` per row vector):

| uPC | LSU | VCU_0 | VCU_1/2 | SCU | Comment |
|-----|-----|-------|---------|-----|---------|
| 0 | LOAD MMEM→V[0] | — | — | — | load row chunk |
| 1 | — | VREDMAX V[0]→S[0] | — | — | partial row max into S[0] |
| 2 | — | — | — | SADD S[0]+S[1]→S[1] | accumulate max across chunks (S[1] holds running max) |

Step 2 — subtract max, apply PWL exp, accumulate sum:

| uPC | LSU | VCU_0 | VCU_1/2 | SCU | Comment |
|-----|-----|-------|---------|-----|---------|
| 3 | LOAD MMEM→V[0] | — | — | — | reload row chunk |
| 4 | STORE V[2]→NMEM | VSUB V[0]-S[1]→V[1] | VNONLINEAR V[1]→V[2] fn=EXP | — | subtract max, exp, stage to NMEM |
| 5 | — | VREDSUM V[2]→S[2] | — | — | partial sum of exp values |
| 6 | — | — | — | SADD S[2]+S[3]→S[3] | accumulate running sum (S[3]) |

Step 3 — divide each exp value by the sum (SDIV gives reciprocal, SMUL scales):

| uPC | LSU | VCU_0 | VCU_1/2 | SCU | Comment |
|-----|-----|-------|---------|-----|---------|
| 7 | — | — | — | SDIV 1/S[3]→S[4] | reciprocal of sum (24 cycles, MPC stalls) |
| 8 | LOAD NMEM→V[2] | — | — | — | reload staged exp values |
| 9 | STORE V[3]→NMEM | VMUL V[2]*S[4]→V[3] | — | — | scale by reciprocal, store final |

### 4.3 LAYERNORM

ISA: `LAYERNORM NMEM[dst] = MMEM[src] (+NMEM[residual])   M×N  flags=RESIDUAL_EN  imm=param_addr`

LayerNorm(x): mean → variance → rsqrt(var+ε) → normalize → scale γ + shift β

Step 1 — (optional) fused residual add, then compute mean:

| uPC | LSU | VCU_0 | VCU_1/2 | SCU | Comment |
|-----|-----|-------|---------|-----|---------|
| 0 | LOAD MMEM→V[0] | — | — | — | load input chunk |
| 1 | LOAD NMEM→V[1] | — | — | — | load residual (skip if !RESIDUAL_EN) |
| 2 | — | VADD V[0]+V[1]→V[0] | — | — | fused residual add |
| 3 | STORE V[0]→NMEM | VREDSUM V[0]→S[0] | — | — | stage x+residual; partial sum for mean |
| 4 | — | — | — | SADD S[0]+S[1]→S[1] | accumulate running sum (S[1]) |

Step 2 — compute variance (sum of squared deviations from mean):

| uPC | LSU | VCU_0 | VCU_1/2 | SCU | Comment |
|-----|-----|-------|---------|-----|---------|
| 5 | — | — | — | SDIV 1/N→S[2] | reciprocal of N for mean (stalls 24 cycles) |
| 6 | — | — | — | SMUL S[1]*S[2]→S[3] | mean = sum / N |
| 7 | LOAD NMEM→V[0] | — | — | — | reload staged x |
| 8 | — | VSUB V[0]-S[3]→V[1] | — | — | deviation = x - mean |
| 9 | — | VMUL V[1]*V[1]→V[2] | VREDSUM V[2]→S[4] | — | deviation^2 + partial var sum |
| 10 | — | — | — | SADD S[4]+S[5]→S[5] | accumulate variance sum |

Step 3 — rsqrt(variance + ε), normalize, apply γ/β:

| uPC | LSU | VCU_0 | VCU_1/2 | SCU | Comment |
|-----|-----|-------|---------|-----|---------|
| 11 | — | — | — | SMUL S[5]*S[2]→S[6] | variance = var_sum / N |
| 12 | — | — | — | SADD S[6]+ε→S[6] | add epsilon (ε pre-loaded in S[7]) |
| 13 | — | VNONLINEAR S[6]→S[8] fn=RSQRT | — | — | rsqrt(var+ε) via PWL |
| 14 | LOAD NMEM→V[0] | — | — | — | reload x (or x+residual) |
| 15 | LOAD NMEM→V[3] | VSUB V[0]-S[3]→V[1] | — | — | reload γ; normalize |
| 16 | LOAD NMEM→V[4] | VMUL V[1]*S[8]→V[2] | VMUL V[2]*V[3]→V[5] | — | scale by rsqrt; apply γ |
| 17 | STORE V[6]→NMEM | VADD V[5]+V[4]→V[6] | — | — | add β; store result |

### 4.4 VADD

ISA: `VADD NMEM[dst] = MMEM[src0] + NMEM[src1]   M×N`

Standalone element-wise add — used for residuals not fused into LAYERNORM.

| uPC | LSU | VCU_0 | VCU_1/2 | SCU | Comment |
|-----|-----|-------|---------|-----|---------|
| 0 | LOAD MMEM→V[0] | — | — | — | load src0 chunk |
| 1 | LOAD NMEM→V[1] | — | — | — | load src1 chunk |
| 2 | STORE V[2]→NMEM | VADD V[0]+V[1]→V[2] | — | — | add + store result |

---

## 5. MPC dispatch table

The MPC uses a small ROM indexed by ISA opcode to find the starting uPC of each
microprogram in the microprogram memory:

| ISA opcode | `opcode_e` value | uPC start |
|-----------|-----------------|-----------|
| `OP_GELU` | `6'h20` | 0 |
| `OP_SOFTMAX` | `6'h21` | 16 |
| `OP_LAYERNORM` | `6'h22` | 32 |
| `OP_VADD` | `6'h23` | 64 |
| `OP_COPY` | `6'h24` | 80 |