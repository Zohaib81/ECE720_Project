<!--
File: sw/docs/isa_spec.md
Owner: akhatgar
Purpose: instruction encoding (opcodes, operands, layout) for the NPE overlay
Depends on: sw/sim/config.py (parameter values)
Integration: mirrored by sw/compiler/isa.py (akhatgar) and rtl/common/npe_pkg.sv (zsaghir);
             decoded by rtl/mem/icu.sv (j782yang) and rtl/nvu/mpc.sv (zsaghir)
Tested by: compiler round-trip tests (asm -> hex -> asm), sim execution of encoder program
Tools: -
-->

# NPE ISA Specification — v1 (DRAFT, revisable)

**Status:** v1. This is the contract that lets the software side (compiler + simulator) and
the hardware side (ICU + MPC) be built in parallel. The paper (Khan et al., FPGA '21)
describes that the ICU dispatches instructions to the functional units (§5.1) and the MPC
expands NVU instructions into micro-op bundles (§6.1), but it **does not define an
encoding** — so we design our own. It only has to be internally consistent across our four
mirrors (compiler ↔ simulator ↔ ICU ↔ MPC) and rich enough to run one BERT encoder.

> **What is and isn't in scope for v1:** v1 expresses a single BERT-Base encoder layer
> (the primary target). It is deliberately *coarse-grained*: one instruction = one whole
> matrix or vector operation. The NVU's internal steps (VRF moves, PWL calls, reductions)
> live **below** this ISA and are produced by the MPC from microprograms — they are NOT
> top-level instructions. See `rtl/docs/microprog_spec.md` (zsaghir) for that lower level.

---

## 1. Machine model

### 1.1 Memories (what an instruction can address)
The ISA names tensors by `(memory_id, base_address, shape)`. There are four address spaces,
matching the paper's data-flow (§5.2, Fig 3):

| id | name | role | written by | read by |
|----|------|------|------------|---------|
| 0 | `EXT`  | external memory (DRAM model) — weights, input, output | host / MWU | MRU |
| 1 | `MIB`  | MMU input buffer — staged operands for the MMU | MRU, NVU(LSU) | MMU |
| 2 | `MMEM` | MMU scratchpad — MMU results, always **16-bit** (§5.4) | MMU | NVU(LSU) |
| 3 | `NMEM` | NVU scratchpad — NVU working data | NVU | MWU, NVU |

The NVU's vector register file (`VRF`, 32 regs) and scalar regs are **not** ISA-addressable;
the MPC manages them internally. The ISA stays at the "tensor living in a buffer" level.

### 1.2 Data types (`dtype` field)
| code | type | used for |
|------|------|----------|
| `0` | `INT8`  | low-precision MMU operands (8-bit path) |
| `1` | `INT16` | default MMU operands; **all MMEM contents** (§5.4) |
| `2` | `INT32` | NVU intermediates (e.g. softmax sum, layernorm variance) |
| `3` | `INT64` | NVU high-precision intermediates (variance accumulation, §4.1.3) |

Fixed-point format (total bits + fraction bits) per dtype is defined in `sw/sim/fixed_point.py`
and `sw/sim/config.py`. The ISA carries only the width code; the frac-bit convention is a
config constant both sides import.

> **Paper anchor (§4.1.3 / §5.4):** "nonlinear computation cannot be fully quantized to
> low-precision … different steps require varying levels of precision." The MMU path is
> 8/16-bit; the NVU needs 32/64-bit intermediates. That is why `dtype` spans 4 widths.

### 1.3 Execution model
- The program is a linear list of instructions in `EXT`, fetched and decoded by the **ICU**.
- The ICU issues each instruction to the owning engine: `MATMUL/LOAD/STORE` → MMU/MRU/MWU;
  `GELU/SOFTMAX/LAYERNORM/VADD` → NVU (via the MPC).
- v1 has **no branches/loops**. The compiler fully unrolls the encoder into a straight-line
  program. (A loop opcode is a future extension — see §6.)
- Ordering: an instruction may read a buffer a previous instruction wrote. v1 assumes
  **in-order completion** (each instruction finishes before the next starts) for the golden
  model. The performance model and RTL may overlap independent instructions (e.g. softmax
  with an independent matmul, §3.4) — overlap is a *performance* concern, not a *functional*
  one, so it does not change the encoding.

---

## 2. Instruction format

Every instruction is a fixed **8 × 32-bit words = 256 bits**. This is generous (not bit-
packed) on purpose: it is trivial to emit/parse, trivial for the ICU to slice, and loads
with one `$readmemh` (8 hex words per instruction). We can tighten the packing later if we
ever care about instruction-memory size; for v1, clarity beats density.

```
 word  bits      field        meaning
 ----  --------  -----------  -------------------------------------------------------
 W0    [31:26]   opcode  (6)  see §3
       [25:24]   dtype   (2)  see §1.2
       [23:16]   flags   (8)  see §2.1
       [15:0]    rsvd    (16) 0 for v1 (version/extension space)
 W1    [31:30]   dst.mem (2)   memory id of destination
       [29:0]    dst.addr(30)  element base address in that memory
 W2    [31:30]   s0.mem  (2)   source-0 memory id
       [29:0]    s0.addr (30)
 W3    [31:30]   s1.mem  (2)   source-1 memory id (unused ops set 0)
       [29:0]    s1.addr (30)
 W4    [31:0]    dim_M   (32)  rows of dst / src0
 W5    [31:0]    dim_N   (32)  cols of dst / src1
 W6    [31:0]    dim_K   (32)  contraction dim (matmul) / unused otherwise
 W7    [31:0]    imm     (32)  opcode-specific (bias addr / scale shift / param addr / head)
```

Addresses are **element indices** (not bytes) within their memory. 30 bits covers any
on-chip buffer or our EXT model. Dims are full 32-bit so FFN's K=3072 etc. never overflow.

### 2.1 `flags` bits (8)
| bit | name | applies to | meaning |
|-----|------|-----------|---------|
| 0 | `BIAS_EN`     | MATMUL | add bias vector (length N) located at `imm` (in same mem as dst's natural bias region; see §3.3) |
| 1 | `TRANSPOSE_B` | MATMUL | treat `src1` as stored `[N×K]` and use its transpose (for `Q·Kᵀ`) |
| 2 | `SCALE_EN`    | MATMUL | arithmetic-right-shift the result by `imm[4:0]` (for `/√dₖ`; √64=8 ⇒ shift 3) |
| 3 | `ACC_EN`      | MATMUL | accumulate into `dst` instead of overwrite (K-tiling) |
| 4 | `RESIDUAL_EN` | LAYERNORM | add `src1` to `src0` element-wise *before* normalizing (fused residual) |
| 5–7 | reserved    | — | 0 for v1 |

> Note: `SCALE_EN` uses `imm[4:0]` (shift amount). `BIAS_EN`/param ops use the full `imm`
> as an address. These never co-occur on the same operand in v1, so sharing `imm` is safe;
> if a future op needs both, promote one to `rsvd` in W0.

---

## 3. Opcode table

| opcode | mnemonic | engine | one-line semantics |
|--------|----------|--------|--------------------|
| `0x00` | `NOP`       | ICU | do nothing (1 cycle) |
| `0x01` | `LOAD`      | MRU | copy `[M×K]` tile `EXT → MIB/NMEM` |
| `0x02` | `STORE`     | MWU | copy `[M×N]` tile `MMEM/NMEM → EXT` |
| `0x10` | `MATMUL`    | MMU | `dst[M×N] = src0[M×K] · src1[K×N]` (+bias/+scale/+acc/transpose) |
| `0x20` | `GELU`      | NVU | `dst[M×N] = gelu(src0[M×N])` |
| `0x21` | `SOFTMAX`   | NVU | `dst[M×N] = softmax(src0[M×N])` row-wise over N |
| `0x22` | `LAYERNORM` | NVU | `dst[M×N] = layernorm(src0 (+src1)) · γ + β` row-wise over N |
| `0x23` | `VADD`      | NVU | `dst[M×N] = src0[M×N] + src1[M×N]` (standalone residual) |
| `0x24` | `COPY`      | NVU | `dst[M×N] = src0[M×N]` — lossless MMEM→MIB staging (Fig 3: "NVU deposits results to the MIB"); added in v1.1 to route matmul outputs back to matmul inputs |
| `0x3F` | `HALT`      | ICU | end of program |

### 3.1 `LOAD` / `STORE`
- `LOAD`:  `src0.mem=EXT`, `dst.mem ∈ {MIB,NMEM}`. Copies an `M×K` tile (`dim_N` ignored).
- `STORE`: `src0.mem ∈ {MMEM,NMEM}`, `dst.mem=EXT`. Copies an `M×N` tile (`dim_K` ignored).
- `dtype` = element width being moved. No computation.

### 3.2 `MATMUL` (the MMU workhorse, paper §5.3)
- Computes `dst[M×N] = src0[M×K] · src1[K×N]`. `dst.mem` **must be `MMEM`** and the result
  is written as **INT16** regardless of input dtype (§5.4 convention) — so downstream NVU
  ops always read 16-bit from MMEM.
- `dtype` selects the operand width (`INT8` or `INT16`); 8-bit packs two MACs per DSP slice
  (§5.3) — a perf detail, functionally just narrower operands.
- Flags: `BIAS_EN` (add length-N bias at `imm`), `TRANSPOSE_B` (use `src1ᵀ`, for `Q·Kᵀ`),
  `SCALE_EN` (`>> imm[4:0]`, for `/√dₖ`), `ACC_EN` (`dst += …`, for tiling K across calls).

### 3.3 `GELU` / `SOFTMAX` / `LAYERNORM` / `VADD` (the NVU, paper §3.3, §6)
These read from `MMEM` (16-bit MMU output) and write to `MIB` (feeding the next matmul) or
`NMEM` (held for a later residual). The MPC turns each into a microprogram (`rtl/docs/microprog_spec.md`):
- `GELU` (eq. 1–2): one pass through the PWL unit (knots = `gelu` table from `sw/sim/pwl.py`).
- `SOFTMAX` (eq. 6): PWL `exp` → row-sum reduce (INT32) → divide. Row length = `dim_N`. `src1` names an NMEM **scratch tile** (same shape) for the exp staging pass — the NVU cannot read MIB back (Fig 3), so intermediates stage through NMEM.
- `LAYERNORM` (eq. 3–5): row mean → variance (INT32/64) → PWL `rsqrt` → normalize → `·γ+β`.
  `γ,β` vectors (length N) live at `imm` (`param_addr`); if `RESIDUAL_EN`, add `src1` first.
- `VADD`: plain element-wise add (used when a residual is *not* fused into a LAYERNORM).

`imm` usage: `LAYERNORM` → `param_addr` of the γ/β block; `GELU/SOFTMAX/VADD` → 0.

---

## 4. Worked example — one BERT encoder as an NPE program

This is the v1 "does the ISA actually express BERT?" proof, and the spec the **compiler**
(`compiler/encoder_program.py`) targets. It follows the op order of the paper's Table 1.
Notation: `MEM[name]` is a symbolic base address the assembler resolves to a number.
Shapes use `L`=seq len, `H`=768, `Dh`=64 (head dim), `F`=3072 (FFN). Biases/LN params are
symbolic addresses passed in `imm`.

```asm
; ---------- stage in inputs / weights ----------
LOAD    MIB[X]   <- EXT[X]                      M=L  K=H            dtype=INT16
LOAD    MIB[Wq]  <- EXT[Wq]                     M=H  K=H            dtype=INT8
LOAD    MIB[Wk]  <- EXT[Wk]                     M=H  K=H            dtype=INT8
LOAD    MIB[Wv]  <- EXT[Wv]                     M=H  K=H            dtype=INT8

; ---------- Q, K, V projections  (X·W + b) ----------
MATMUL  MMEM[Q]  = MIB[X] * MIB[Wq]   M=L N=H K=H  flags=BIAS_EN  imm=bq
MATMUL  MMEM[K]  = MIB[X] * MIB[Wk]   M=L N=H K=H  flags=BIAS_EN  imm=bk
MATMUL  MMEM[V]  = MIB[X] * MIB[Wv]   M=L N=H K=H  flags=BIAS_EN  imm=bv

; ---------- attention, per head h = 0..11  (compiler unrolls the loop) ----------
; scores = Q_h · K_hᵀ / sqrt(Dh)      (Dh=64 -> shift 3)
MATMUL  MMEM[S]  = MMEM[Qh] * MMEM[Kh] M=L N=L K=Dh flags=TRANSPOSE_B|SCALE_EN imm=3
SOFTMAX NMEM[P]  = MMEM[S]             M=L N=L
MATMUL  MMEM[Zh] = NMEM[P] * MMEM[Vh]  M=L N=Dh K=L
;   (Zh written into the h-th column block of MMEM[Z]; repeat for all 12 heads)

; ---------- output projection + residual + layernorm ----------
LOAD    MIB[Wo]  <- EXT[Wo]                     M=H  K=H            dtype=INT8
MATMUL  MMEM[O]  = MMEM[Z] * MIB[Wo]  M=L N=H K=H flags=BIAS_EN imm=bo
LAYERNORM NMEM[X1] = MMEM[O] + MIB[X] M=L N=H flags=RESIDUAL_EN imm=ln1_params

; ---------- feed-forward (X1·W1+b1 -> GELU -> ·W2+b2) ----------
LOAD    MIB[W1]  <- EXT[W1]                     M=H  K=F            dtype=INT8
MATMUL  MMEM[Hpre] = NMEM[X1] * MIB[W1] M=L N=F K=H flags=BIAS_EN imm=b1
GELU    NMEM[Hact] = MMEM[Hpre]        M=L N=F
LOAD    MIB[W2]  <- EXT[W2]                     M=F  K=H            dtype=INT8
MATMUL  MMEM[X2] = NMEM[Hact] * MIB[W2] M=L N=H K=F flags=BIAS_EN imm=b2
LAYERNORM NMEM[X3] = MMEM[X2] + NMEM[X1] M=L N=H flags=RESIDUAL_EN imm=ln2_params

; ---------- write result ----------
STORE   EXT[out] <- NMEM[X3]           M=L N=H
HALT
```

**Two refinements the compiler handles (flagged, not blockers for v1):**
1. *Per-head attention.* The score/softmax/context triple runs once per head (12×). The
   compiler emits the unrolled sequence with `Qh/Kh/Vh` pointing at the h-th 64-col slice of
   `Q/K/V` and accumulates each `Zh` into the right slice of `Z`. (Mechanically just address
   arithmetic on the same three opcodes.)
2. *Tiling.* If a weight tile (e.g. `W1` is 768×3072) exceeds buffer capacity, the compiler
   splits the matmul along K/N into multiple `MATMUL`s with `ACC_EN`. Functionally identical;
   it just means more instructions. v1 may assume buffers are big enough and add tiling later.

---

## 5. The four mirrors (keep these in lockstep)

This spec is the **single source of truth**. Four artifacts must agree with it; if this file
changes, all four change in the same merge request:

| mirror | owner | what it must match |
|--------|-------|--------------------|
| `sw/compiler/isa.py` | akhatgar | one Python class per opcode; field names + encoding from §2–§3 |
| `sim` executor (in `sim/`) | akhatgar | semantics in §3 (this is the golden behavior) |
| `rtl/common/npe_pkg.sv` `opcode_e` enum | zsaghir | opcode values in §3; field widths in §2 |
| `rtl/mem/icu.sv` decode | j782yang | slices W0–W7 per §2; routes by opcode per §3 |

The opcode numbers in §3 are the canonical values. **Do not invent a second numbering** in
the SV enum — copy these.

---

## 6. Known-open / revisable (so reviewers know what's deliberately deferred)
- **Control flow:** no loop/branch in v1 (encoder is unrolled). A `LOOP`/`REPEAT` opcode is
  the natural extension if instruction count gets unwieldy (multi-layer BERT).
- **Bias/param memory:** v1 puts bias and γ/β in `EXT` and passes their base in `imm`.
  If we'd rather pre-stage them in a buffer, only §3.2/§3.3 wording changes, not the format.
- **`imm` overloading:** shift-amount vs address share `imm`; fine for v1 (never collide).
- **Exact fixed-point frac bits per dtype:** owned by `sw/sim/config.py` + `sw/sim/fixed_point.py`,
  intentionally *not* hard-coded here so we can tune precision without touching the encoding.
- **8 heads vs full-matrix attention:** v1 example shows per-head; a batched-all-heads form
  is a compiler optimization, same opcodes.

Changes go through a merge request that updates this file **and** the four mirrors in §5.
