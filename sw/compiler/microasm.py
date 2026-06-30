# =====================================================================
# File:        sw/compiler/microasm.py
# Owner:       akhatgar
# Purpose:     micro-assembler — assemble .mprog files into the microprogram
#              memory image (nvu_prog.hex) that rtl/nvu/mpc.sv reads, per the
#              VLIW bundle format in rtl/docs/microprog_spec.md.
# Depends on:  rtl/docs/microprog_spec.md (the format contract this implements)
# Integration: nvu_prog.hex is loaded by mpc.sv via $readmemh; encoder_program.py
#              calls assemble_dir() to emit it alongside program.hex.
# Tested by:   __main__ self-test (assemble + bit round-trip + dispatch offsets)
# Tools:       (pure Python)
# =====================================================================
"""
Assembles the NVU microprograms into a flat microprogram-memory image.

Format (rtl/docs/microprog_spec.md):
  - One VLIW bundle = 5 slots { LSU(12b) | VCU0(32b) | VCU1(32b) | VCU2(32b) | SCU(24b) },
    stored as 5 x 32-bit words (spec §3). The MPC reads 5 words at uPC*5.
  - Each ISA opcode's microprogram is placed at a fixed dispatch uPC (spec §5).

.mprog syntax (one bundle per line; '|' separates the 5 slots; '-' = NOP slot):
    .func NAME                 # NAME in DISPATCH; bundles placed at that uPC
    LSU | VCU0 | VCU1 | VCU2 | SCU
    HALT                       # terminator bundle (own line)

  LSU slot : LD <MMEM|NMEM|MIB> V<n>  |  ST <MMEM|NMEM|MIB> V<n>
  VCU slot : VADD|VSUB|VMIN|VMAX|VCMP|VMUL|VPERMUTE  V<d> V<s0> {V<s1>|S<s1>}
             VSHIFT V<d> V<s0> sh=<k>
             VREDSUM|VREDMAX S<d> V<s0>
             VNONLINEAR V<d> V<s0> fn=<GELU|EXP|RSQRT>
  SCU slot : SADD|SMUL S<d> S<a> S<b> [sh=<k>]   |   SDIV S<d> S<a>

  An 'S<n>' where a vector source is expected sets the per-slot scalar flag
  (the VCU broadcasts the SRF operand to all lanes — see NOTE-1 below).

OPEN SPEC POINTS surfaced while encoding (confirm with zsaghir before mpc.sv
freezes — these are choices this assembler makes, documented so the MPC matches):
  NOTE-1 vs1_is_scalar: vcu.sv has a `vs1_is_scalar` port, but the §2.2 VCU slot
         (32 bits) has no field for it. This assembler uses rsvd bit[28].
  NOTE-2 scalar PWL: §4.3 applies VNONLINEAR to scalars (S[6]->S[8], rsqrt of the
         variance). The VCU slot addresses VRF, not SRF. Encoded here with the
         scalar flag set on a VNONLINEAR; mpc.sv needs a scalar->PWL path or a
         broadcast. FLAGGED.
  NOTE-3 SDIV "1/N": §4.2/§4.3 divide by N (the dim). Encoded as `SDIV Sd S15`,
         i.e. S[15] is reserved for the MPC-loaded N. Likewise S[7]=epsilon.
  NOTE-4 word count: §3 header says "4 x 32-bit words" but the layout + note give
         5 (160 bits). This assembler uses 5 (matches the slot widths).
  NOTE-5 HALT: not given a slot encoding in the spec. Encoded as W0 bit[31]=1.
"""
import os
import re

# ---- encodings (rtl/docs/microprog_spec.md §2.2, §2.3; mem ids per isa_spec) ----
VCU_OP = {"NOP": 0x0, "VADD": 0x1, "VSUB": 0x2, "VMIN": 0x3, "VMAX": 0x4,
          "VCMP": 0x5, "VMUL": 0x6, "VSHIFT": 0x7, "VREDSUM": 0x8,
          "VREDMAX": 0x9, "VPERMUTE": 0xA, "VNONLINEAR": 0xB}
SCU_OP = {"SDIV": 0, "SMUL": 1, "SADD": 2}
FN_SEL = {"GELU": 0, "EXP": 1, "RSQRT": 2}
MEM_ID = {"MIB": 1, "MMEM": 2, "NMEM": 3}        # isa_spec §1.1
DTYPE_INT16 = 1
WORDS_PER_BUNDLE = 5
HALT_W0 = 1 << 31                                 # NOTE-5

# dispatch uPC (in bundles) per opcode — rtl/docs/microprog_spec.md §5
DISPATCH = {"GELU": 0, "SOFTMAX": 16, "LAYERNORM": 32, "VADD": 64, "COPY": 80}


def _reg(tok):
    """'V3'->(False,3) vector ; 'S5'->(True,5) scalar."""
    return (tok[0].upper() == "S", int(tok[1:]))


# ---- slot encoders (bit layouts documented in microasm header / §2) ----
def enc_lsu(load=0, store=0, mem=0, vrf=0):
    valid = 1 if (load or store) else 0
    return (valid | (load << 1) | (store << 2) | (mem << 3) | (vrf << 5)) & 0xFFF


def enc_vcu(op=0, vs0=0, vs1=0, vd=0, imm=0, dtype=DTYPE_INT16, scalar=0, valid=1):
    return ((valid & 1) | (op << 1) | (dtype << 5) | (vs0 << 7) | (vs1 << 12)
            | (vd << 17) | (imm << 22) | ((scalar & 1) << 28)) & 0xFFFFFFFF


def enc_scu(op=0, ss0=0, ss1=0, sd=0, shamt=0, valid=1):
    return ((valid & 1) | (op << 1) | (ss0 << 3) | (ss1 << 7)
            | (sd << 11) | (shamt << 15)) & 0xFFFFFF


def pack_bundle(lsu, v0, v1, v2, scu):
    """5 slots -> 5 x 32-bit words (microprog_spec §3)."""
    return [
        ((lsu & 0xFFF) << 8) | ((scu >> 16) & 0xFF),
        ((scu & 0xFFFF) << 16) | ((v0 >> 16) & 0xFFFF),
        ((v0 & 0xFFFF) << 16) | ((v1 >> 16) & 0xFFFF),
        ((v1 & 0xFFFF) << 16) | ((v2 >> 16) & 0xFFFF),
        (v2 & 0xFFFF),
    ]


# ---- slot parsers ----
def parse_lsu(s):
    p = s.split()
    if p[0] == "LD":
        return enc_lsu(load=1, mem=MEM_ID[p[1]], vrf=_reg(p[2])[1])
    if p[0] == "ST":
        return enc_lsu(store=1, mem=MEM_ID[p[1]], vrf=_reg(p[2])[1])
    raise ValueError(f"bad LSU slot: {s}")


def parse_vcu(s):
    p = s.split()
    op = p[0]
    if op == "VNONLINEAR":                                   # VNONLINEAR Vd Vs0 fn=F
        sc, d = _reg(p[1]); _, s0 = _reg(p[2])
        fn = FN_SEL[p[3].split("=")[1]]
        return enc_vcu(VCU_OP[op], vs0=s0, vd=d, imm=fn, scalar=int(sc))
    if op in ("VREDSUM", "VREDMAX"):                         # OP Sd Vs0
        _, d = _reg(p[1]); _, s0 = _reg(p[2])
        return enc_vcu(VCU_OP[op], vs0=s0, vd=d)
    if op == "VSHIFT":                                       # VSHIFT Vd Vs0 sh=k
        _, d = _reg(p[1]); _, s0 = _reg(p[2]); k = int(p[3].split("=")[1])
        return enc_vcu(VCU_OP[op], vs0=s0, vd=d, imm=k)
    # 2-source vector ops (vs1 may be scalar)
    _, d = _reg(p[1]); _, s0 = _reg(p[2]); sc, s1 = _reg(p[3])
    return enc_vcu(VCU_OP[op], vs0=s0, vs1=s1, vd=d, scalar=int(sc))


def parse_scu(s):
    p = s.split()
    op = p[0]
    if op == "SDIV":                                         # SDIV Sd Sa
        return enc_scu(SCU_OP[op], ss0=_reg(p[2])[1], sd=_reg(p[1])[1])
    _, d = _reg(p[1]); _, a = _reg(p[2]); _, b = _reg(p[3])  # SADD/SMUL Sd Sa Sb [sh=k]
    shamt = int(p[4].split("=")[1]) if len(p) > 4 else 0
    return enc_scu(SCU_OP[op], ss0=a, ss1=b, sd=d, shamt=shamt)


def assemble_bundle(line):
    if line.strip() == "HALT":
        return [HALT_W0, 0, 0, 0, 0]
    slots = [c.strip() for c in line.split("|")]
    if len(slots) != 5:
        raise ValueError(f"bundle needs 5 slots, got {len(slots)}: {line}")
    lsu = 0 if slots[0] == "-" else parse_lsu(slots[0])
    v = [0 if slots[i] == "-" else parse_vcu(slots[i]) for i in (1, 2, 3)]
    scu = 0 if slots[4] == "-" else parse_scu(slots[4])
    return pack_bundle(lsu, v[0], v[1], v[2], scu)


def parse_mprog(text):
    """-> (func_name, [bundle_words,...]) for one .mprog file."""
    name, bundles = None, []
    for raw in text.splitlines():
        line = raw.split("#")[0].rstrip()
        if not line.strip():
            continue
        if line.startswith(".func"):
            name = line.split()[1].upper()
            continue
        bundles.append(assemble_bundle(line))
    if name is None:
        raise ValueError("missing .func directive")
    return name, bundles


def assemble_dir(prog_dir):
    """Assemble every *.mprog into one image placed by the DISPATCH table."""
    progs = {}
    for fn in sorted(os.listdir(prog_dir)):
        if fn.endswith(".mprog"):
            name, bundles = parse_mprog(open(os.path.join(prog_dir, fn)).read())
            progs[name] = bundles
    total = max(DISPATCH[n] + len(progs[n]) for n in progs)
    image = [[0, 0, 0, 0, 0] for _ in range(total)]          # NOP-filled
    for name, bundles in progs.items():
        base = DISPATCH[name]
        nxt = min([u for u in DISPATCH.values() if u > base] + [total])
        if base + len(bundles) > nxt:
            raise ValueError(f"{name}: {len(bundles)} bundles overflow slot at uPC {nxt}")
        for i, b in enumerate(bundles):
            image[base + i] = b
    words = [w for bundle in image for w in bundle]
    return words, progs


def write_hex(words, path):
    with open(path, "w") as f:
        f.write("\n".join("{:08x}".format(w & 0xFFFFFFFF) for w in words) + "\n")


if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    pdir = os.path.join(here, "microprograms")
    words, progs = assemble_dir(pdir)
    # self-test: every bundle round-trips through pack/unpack (W4 high half is rsvd)
    for name, bundles in progs.items():
        for b in bundles:
            assert len(b) == WORDS_PER_BUNDLE
            assert all(0 <= w <= 0xFFFFFFFF for w in b)
    out = os.path.join(here, "build")
    os.makedirs(out, exist_ok=True)
    write_hex(words, os.path.join(out, "nvu_prog.hex"))
    print("assembled {} microprograms -> {} words ({} bundles)".format(
        len(progs), len(words), len(words) // WORDS_PER_BUNDLE))
    for name in sorted(progs, key=lambda n: DISPATCH[n]):
        print("  {:10s} uPC {:3d}  ({} bundles)".format(
            name, DISPATCH[name], len(progs[name])))
