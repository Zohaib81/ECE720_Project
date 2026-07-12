# =====================================================================
# File:        sw/compiler/encoder_program.py
# Owner:       akhatgar
# Purpose:     THE COMPILER: one BERT encoder -> NPE instruction stream +
#              external-memory image + golden tensors + manifest
# Depends on:  isa.py, assembler.py, ../sim/{bert_ref, bert_ref_fixed, pwl_fixed}
# Integration: emits build/{program.hex, ext_mem.hex, manifest.json, golden.npz}
#              consumed by rtl (ICU + ext_mem_model) and testing/e2e
# Tested by:   testing/e2e/test_encoder.py (the L10 run compares the RTL's
#              X1/X3 regions BIT-EXACTLY against golden.npz)
# Tools:       python, numpy
# =====================================================================
"""
Usage: python compiler/encoder_program.py [--seq 16] [--source synthetic]

Lowering strategy (mirrors sw/sim/bert_ref_fixed.py op-for-op — the two files
are the same algorithm rendered as instructions and as math):

  * head-major layout: per-head weight slices (Wq_h etc.) are packed
    contiguously in external memory so every matmul operand is contiguous
    (row stride == its K), satisfying the MMU addressing contract.
  * output projection accumulates per head with ACC_EN (bias on head 0).
  * X1 bounces NMEM -> EXT -> MIB because matmul operands must come from MIB
    and the NVU cannot write... it CAN write MIB, but X1 is also the residual
    for the second layernorm, which must be NVU-readable (NMEM). One STORE +
    one LOAD costs ~2*L*768/8 cycles — negligible, and keeps Fig-3 dataflow.
  * dims constraint: seq_len % 16 == 0 (K of the P*V matmul), N % NUM_PE == 0.

Memory maps are bump-allocated and recorded in manifest.json so tests address
regions by name, never by magic number.
"""
import argparse
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "sim"))

from isa import Instr, Op, Operand, Mem, Flag, DType   # noqa: E402
import assembler                                        # noqa: E402
import bert_ref                                         # noqa: E402
import bert_ref_fixed                                   # noqa: E402

H, DH, F = 768, 64, 3072


class Bump:
    def __init__(self):
        self.top = 0
        self.map = {}

    def alloc(self, name, count):
        addr = self.top
        self.map[name] = {"addr": addr, "count": int(count)}
        self.top += int(count)
        return addr


def build(seq_len=16, source="synthetic", seed=0, out_dir=None):
    assert seq_len % 16 == 0, "seq_len must be a multiple of 16 (MMU K-chunk)"
    L = seq_len
    heads = H // DH

    w = bert_ref.load_weights(source, seq_len=L, seed=seed)
    wq, gold = bert_ref_fixed.run_from_float(w)

    # ---------------- external memory image ----------------
    ext = Bump()
    img = {}

    def place(name, arr):
        arr = np.asarray(arr, dtype=np.int64)
        a = ext.alloc(name, arr.size)
        img[name] = arr.flatten()
        return a

    eX = place("X", wq["X"])
    eWq = [place(f"Wq{h}", wq["Wq"][:, h*DH:(h+1)*DH]) for h in range(heads)]
    eWk = [place(f"Wk{h}", wq["Wk"][:, h*DH:(h+1)*DH]) for h in range(heads)]
    eWv = [place(f"Wv{h}", wq["Wv"][:, h*DH:(h+1)*DH]) for h in range(heads)]
    eWo = [place(f"Wo{h}", wq["Wo"][h*DH:(h+1)*DH, :]) for h in range(heads)]
    ebq = [place(f"bq{h}", wq["bq"][h*DH:(h+1)*DH]) for h in range(heads)]
    ebk = [place(f"bk{h}", wq["bk"][h*DH:(h+1)*DH]) for h in range(heads)]
    ebv = [place(f"bv{h}", wq["bv"][h*DH:(h+1)*DH]) for h in range(heads)]
    ebo = place("bo", wq["bo"])
    eW1 = place("W1", wq["W1"])
    eb1 = place("b1", wq["b1"])
    eW2 = place("W2", wq["W2"])
    eb2 = place("b2", wq["b2"])
    eln1 = place("ln1", np.concatenate([wq["ln1_g"], wq["ln1_b"]]))
    eln2 = place("ln2", np.concatenate([wq["ln2_g"], wq["ln2_b"]]))
    eX1 = ext.alloc("X1_out", L * H)         # written back by the program
    eX3 = ext.alloc("X3_out", L * H)         # final output

    # ---------------- on-chip allocations ----------------
    mib = Bump()                              # MMU input buffer
    mX   = mib.alloc("X", L * H)
    mQ   = mib.alloc("Qh", L * DH)
    mK   = mib.alloc("Kh", L * DH)
    mV   = mib.alloc("Vh", L * DH)
    mP   = mib.alloc("Ph", L * L)
    mZ   = mib.alloc("Zh", L * DH)
    mWh  = mib.alloc("W_head", H * DH)        # per-head weight slot (reused)
    mBh  = mib.alloc("b_head", DH)
    mWo  = mib.alloc("Wo_head", DH * H)
    mBo  = mib.alloc("bo", H)
    mX1  = mib.alloc("X1", L * H)
    mHa  = mib.alloc("Hact", L * F)
    mW1  = mib.alloc("W1", H * F)
    mB1  = mib.alloc("b1", F)
    # PHASE REUSE: W1/b1 are dead once Hpre is computed, so W2/b2 overwrite
    # their MIB regions (same shape) — without this the buffer overflows 2^22
    # and wraps onto live tensors. This is the staged-load policy a real MIB
    # capacity forces (see rtl/docs/mmu_memory_spec.md "shared staging").
    mW2, mB2 = mW1, mB1
    assert mib.top <= 2**22, f"MIB allocation overflows: {mib.top:,} elements"

    mm = Bump()                               # MMU scratchpad (MMEM)
    aQKV = mm.alloc("proj", L * DH)           # Qh/Kh/Vh transit one at a time
    aS   = mm.alloc("S", L * L)
    aZ   = mm.alloc("Z", L * DH)
    aO   = mm.alloc("O", L * H)
    aH   = mm.alloc("Hpre", L * F)
    aX2  = mm.alloc("X2", L * H)
    assert mm.top <= 2**19, f"MMEM allocation overflows: {mm.top:,}"

    nm = Bump()                               # NVU scratchpad (NMEM)
    nX   = nm.alloc("X_res", L * H)
    nP1  = nm.alloc("ln1_params", 2 * H)
    nP2  = nm.alloc("ln2_params", 2 * H)
    nScr = nm.alloc("softmax_scratch", L * L)
    nX1  = nm.alloc("X1", L * H)
    nX3  = nm.alloc("X3", L * H)
    assert nm.top <= 2**19, f"NMEM allocation overflows: {nm.top:,}"

    # ---------------- instruction stream ----------------
    P: list = []
    E, MI, MM, NM = Mem.EXT, Mem.MIB, Mem.MMEM, Mem.NMEM

    def LOAD(dst_mem, dst, src, m, k):
        P.append(Instr(Op.LOAD, dst=Operand(dst_mem, dst), s0=Operand(E, src),
                       M=m, K=k, dtype=DType.INT16))

    def STORE(dst, src, m, n):
        P.append(Instr(Op.STORE, dst=Operand(E, dst), s0=Operand(NM, src),
                       M=m, N=n, dtype=DType.INT16))

    def MATMUL(dst, s0, s1, m, n, k, flags=0, imm=0):
        P.append(Instr(Op.MATMUL, dst=Operand(MM, dst), s0=Operand(MI, s0),
                       s1=Operand(MI, s1), M=m, N=n, K=k, flags=flags, imm=imm))

    def NVU(op, dst_mem, dst, s0, m, n, s1_mem=NM, s1=0, flags=0, imm=0):
        P.append(Instr(op, dst=Operand(dst_mem, dst), s0=Operand(MM, s0),
                       s1=Operand(s1_mem, s1), M=m, N=n, flags=flags, imm=imm))

    # stage in the shared tensors
    LOAD(MI, mX, eX, L, H)
    LOAD(NM, nX, eX, L, H)
    LOAD(NM, nP1, eln1, 2, H)
    LOAD(NM, nP2, eln2, 2, H)
    LOAD(MI, mBo, ebo, 1, H)
    # attention, head by head
    for h in range(heads):
        for (eW, eb, mdst) in ((eWq[h], ebq[h], mQ), (eWk[h], ebk[h], mK),
                               (eWv[h], ebv[h], mV)):
            LOAD(MI, mWh, eW, H, DH)
            LOAD(MI, mBh, eb, 1, DH)
            MATMUL(aQKV, mX, mWh, L, DH, H, flags=Flag.BIAS_EN, imm=mBh)
            NVU(Op.COPY, MI, mdst, aQKV, L, DH)
        MATMUL(aS, mQ, mK, L, L, DH,
               flags=Flag.TRANSPOSE_B | Flag.SCALE_EN, imm=3)
        NVU(Op.SOFTMAX, MI, mP, aS, L, L, s1=nScr)
        MATMUL(aZ, mP, mV, L, DH, L)
        NVU(Op.COPY, MI, mZ, aZ, L, DH)
        LOAD(MI, mWo, eWo[h], DH, H)
        fl = Flag.ACC_EN if h > 0 else Flag.BIAS_EN
        MATMUL(aO, mZ, mWo, L, H, DH, flags=fl, imm=mBo)
    # layernorm 1 (residual = X) and the X1 bounce
    NVU(Op.LAYERNORM, NM, nX1, aO, L, H, s1=nX,
        flags=Flag.RESIDUAL_EN, imm=nP1)
    STORE(eX1, nX1, L, H)
    LOAD(MI, mX1, eX1, L, H)
    # feed-forward
    LOAD(MI, mW1, eW1, H, F)
    LOAD(MI, mB1, eb1, 1, F)
    MATMUL(aH, mX1, mW1, L, F, H, flags=Flag.BIAS_EN, imm=mB1)
    NVU(Op.GELU, MI, mHa, aH, L, F)
    LOAD(MI, mW2, eW2, F, H)
    LOAD(MI, mB2, eb2, 1, H)
    MATMUL(aX2, mHa, mW2, L, H, F, flags=Flag.BIAS_EN, imm=mB2)
    NVU(Op.LAYERNORM, NM, nX3, aX2, L, H, s1_mem=NM, s1=nX1,
        flags=Flag.RESIDUAL_EN, imm=nP2)
    STORE(eX3, nX3, L, H)
    P.append(Instr(Op.HALT))

    # ---------------- emit artifacts ----------------
    out_dir = out_dir or os.path.join(HERE, "build")
    os.makedirs(out_dir, exist_ok=True)
    assembler.write_hex(P, os.path.join(out_dir, "program.hex"))
    with open(os.path.join(out_dir, "program.dis"), "w") as f:
        f.write(assembler.disassemble(P) + "\n")

    image = np.zeros(ext.top, dtype=np.int64)
    for name, flat in img.items():
        a = ext.map[name]["addr"]
        image[a:a + flat.size] = flat
    with open(os.path.join(out_dir, "ext_mem.hex"), "w") as f:
        for v in image:
            f.write(format(int(v) & 0xFFFF, "04x") + "\n")

    np.savez(os.path.join(out_dir, "golden.npz"),
             X1=np.asarray(gold["X1"]), X3=np.asarray(gold["X3"]),
             O=np.asarray(gold["O"]), Hact=np.asarray(gold["Hact"]))
    manifest = {
        "seq_len": L, "instructions": len(P),
        "ext": ext.map, "mib": mib.map, "mmem": mm.map, "nmem": nm.map,
    }
    with open(os.path.join(out_dir, "manifest.json"), "w") as f:
        json.dump(manifest, f, indent=1)
    return manifest


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--seq", type=int, default=16)
    ap.add_argument("--source", default="synthetic")
    a = ap.parse_args()
    m = build(seq_len=a.seq, source=a.source)
    print(f"seq {m['seq_len']}: {m['instructions']} instructions; "
          f"EXT image {m['ext']['X3_out']['addr'] + m['ext']['X3_out']['count']:,} elements")
    print("wrote compiler/build/{program.hex, program.dis, ext_mem.hex, golden.npz, manifest.json}")
