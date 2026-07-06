# =====================================================================
# File:        sw/compiler/microasm.py
# Owner:       akhatgar
# Purpose:     micro-assembler — assemble .mprog files into the microprogram
#              memory image (nvu_prog.hex) that rtl/nvu/mpc.sv reads, per the
#              VLIW bundle format in rtl/docs/microprog_spec.md.
# Depends on:  rtl/docs/microprog_spec.md (format contract, + v1.1 extensions
#              in the W0 reserved field documented below)
# Integration: nvu_prog.hex is loaded by mpc.sv via $readmemh; encoder_program.py
#              calls assemble_dir() to emit it alongside program.hex.
# Tested by:   __main__ self-test (assemble + dispatch layout checks)
# Tools:       (pure Python)
# =====================================================================
"""
Assembles the NVU microprograms into a flat microprogram-memory image.

Format (rtl/docs/microprog_spec.md):
  - One VLIW bundle = { LSU(12b) | VCU0(32b) | VCU1(32b) | VCU2(32b) | SCU(24b) },
    stored as 5 x 32-bit words (spec section 3). The MPC reads 5 words at uPC*5.
  - Each ISA opcode's microprogram sits at a fixed dispatch uPC (spec section 5).

v1.1 extensions (encoded in the W0 reserved bits; decoded by mpc.sv):
  W0[31]    HALT guard
  W0[23]    SKIP_IF_NO_RESIDUAL   -- bundle prefixed with `?res`
  W0[22:20] LSU region select: 0=@s0 1=@s1 2=@dst 3=@prm 4=@prm2
            (which ISA operand region the transfer addresses; the MPC adds the
             row/chunk offset. Defaults: LD -> @s0, ST -> @dst.)

.mprog syntax (one bundle per line; '|' separates slots; '-' = NOP slot):
    .func NAME                 # NAME in DISPATCH; bundles placed at that uPC
    [?res] LSU | VCU0 | VCU1 | VCU2 | SCU
    HALT

  LSU  : LD <MMEM|NMEM|MIB> V<n> [@s0|@s1|@dst|@prm|@prm2]
         ST <MMEM|NMEM|MIB> V<n> [@...]
  VCU  : VADD|VSUB|VMIN|VMAX|VCMP|VPERMUTE V<d> V<s0> {V<s1>|S<s1>}
         VMUL V<d> V<s0> {V<s1>|S<s1>} [sh=<k>]     # product >>> k, then sat16
         VSHIFT V<d> V<s0> sh=<k>
         VREDSUM|VREDMAX S<d> V<s0>
         VNONLINEAR {V<d>|S<d>} {V<s0>|S<s0>} fn=<GELU|EXP|RSQRT>
  SCU  : SADD|SMUL S<d> S<a> S<b> [sh=<k>]  |  SDIV S<d> S<a>

Scalar conventions (the MPC pre-loads): S15 = N (row length), S7 = epsilon.
An S-register where a vector source is expected sets the slot's scalar flag
(bit 28): the VCU broadcasts the SRF operand across lanes; a scalar
destination on VNONLINEAR routes lane 0 back to the SRF.
"""
import os

VCU_OP = {"NOP": 0x0, "VADD": 0x1, "VSUB": 0x2, "VMIN": 0x3, "VMAX": 0x4,
          "VCMP": 0x5, "VMUL": 0x6, "VSHIFT": 0x7, "VREDSUM": 0x8,
          "VREDMAX": 0x9, "VPERMUTE": 0xA, "VNONLINEAR": 0xB}
SCU_OP = {"SDIV": 0, "SMUL": 1, "SADD": 2}
FN_SEL = {"GELU": 0, "EXP": 1, "RSQRT": 2}
MEM_ID = {"MIB": 1, "MMEM": 2, "NMEM": 3}
REGION = {"@s0": 0, "@s1": 1, "@dst": 2, "@prm": 3, "@prm2": 4}
DTYPE_INT16 = 1
WORDS_PER_BUNDLE = 5
HALT_W0 = 1 << 31
SKIPRES_BIT = 1 << 23

DISPATCH = {"GELU": 0, "SOFTMAX": 16, "LAYERNORM": 32, "VADD": 64, "COPY": 80}


def _reg(tok):
    return (tok[0].upper() == "S", int(tok[1:]))


def _shamt(tokens):
    for t in tokens:
        if t.startswith("sh="):
            return int(t.split("=")[1])
    return 0


def enc_lsu(load=0, store=0, mem=0, vrf=0):
    valid = 1 if (load or store) else 0
    return (valid | (load << 1) | (store << 2) | (mem << 3) | (vrf << 5)) & 0xFFF


def enc_vcu(op=0, vs0=0, vs1=0, vd=0, imm=0, dtype=DTYPE_INT16, scalar=0, valid=1):
    return ((valid & 1) | (op << 1) | (dtype << 5) | (vs0 << 7) | (vs1 << 12)
            | (vd << 17) | (imm << 22) | ((scalar & 1) << 28)) & 0xFFFFFFFF


def enc_scu(op=0, ss0=0, ss1=0, sd=0, shamt=0, valid=1):
    return ((valid & 1) | (op << 1) | (ss0 << 3) | (ss1 << 7)
            | (sd << 11) | (shamt << 15)) & 0xFFFFFF


def pack_bundle(lsu, v0, v1, v2, scu, w0_extra=0):
    return [
        (w0_extra & 0xFFF00000) | ((lsu & 0xFFF) << 8) | ((scu >> 16) & 0xFF),
        ((scu & 0xFFFF) << 16) | ((v0 >> 16) & 0xFFFF),
        ((v0 & 0xFFFF) << 16) | ((v1 >> 16) & 0xFFFF),
        ((v1 & 0xFFFF) << 16) | ((v2 >> 16) & 0xFFFF),
        (v2 & 0xFFFF),
    ]


def parse_lsu(s):
    """-> (slot_bits, region_sel)"""
    p = s.split()
    region = None
    for t in p:
        if t in REGION:
            region = REGION[t]
    if p[0] == "LD":
        if region is None:
            region = REGION["@s0"]
        return enc_lsu(load=1, mem=MEM_ID[p[1]], vrf=_reg(p[2])[1]), region
    if p[0] == "ST":
        if region is None:
            region = REGION["@dst"]
        return enc_lsu(store=1, mem=MEM_ID[p[1]], vrf=_reg(p[2])[1]), region
    raise ValueError(f"bad LSU slot: {s}")


def parse_vcu(s):
    p = s.split()
    op = p[0]
    if op == "VNONLINEAR":                       # VNONLINEAR {V|S}d {V|S}s0 fn=F
        scd, d = _reg(p[1])
        scs, s0 = _reg(p[2])
        fn = FN_SEL[p[3].split("=")[1]]
        return enc_vcu(VCU_OP[op], vs0=s0, vd=d, imm=fn, scalar=int(scd or scs))
    if op in ("VREDSUM", "VREDMAX"):             # OP Sd Vs0
        _, d = _reg(p[1]); _, s0 = _reg(p[2])
        return enc_vcu(VCU_OP[op], vs0=s0, vd=d)
    if op == "VSHIFT":                           # VSHIFT Vd Vs0 sh=k
        _, d = _reg(p[1]); _, s0 = _reg(p[2])
        return enc_vcu(VCU_OP[op], vs0=s0, vd=d, imm=_shamt(p))
    # 2-source ops; vs1 may be scalar; VMUL takes optional sh=
    _, d = _reg(p[1]); _, s0 = _reg(p[2]); sc, s1 = _reg(p[3])
    return enc_vcu(VCU_OP[op], vs0=s0, vs1=s1, vd=d,
                   imm=_shamt(p), scalar=int(sc))


def parse_scu(s):
    p = s.split()
    op = p[0]
    if op == "SDIV":                             # SDIV Sd Sa
        return enc_scu(SCU_OP[op], ss0=_reg(p[2])[1], sd=_reg(p[1])[1])
    _, d = _reg(p[1]); _, a = _reg(p[2]); _, b = _reg(p[3])
    return enc_scu(SCU_OP[op], ss0=a, ss1=b, sd=d, shamt=_shamt(p))


def assemble_bundle(line):
    if line.strip() == "HALT":
        return [HALT_W0, 0, 0, 0, 0]
    w0_extra = 0
    body = line.strip()
    if body.startswith("?res"):
        w0_extra |= SKIPRES_BIT
        body = body[4:].strip()
    slots = [c.strip() for c in body.split("|")]
    if len(slots) != 5:
        raise ValueError(f"bundle needs 5 slots, got {len(slots)}: {line}")
    if slots[0] == "-":
        lsu, region = 0, 0
    else:
        lsu, region = parse_lsu(slots[0])
    w0_extra |= (region & 0x7) << 20
    v = [0 if slots[i] == "-" else parse_vcu(slots[i]) for i in (1, 2, 3)]
    scu = 0 if slots[4] == "-" else parse_scu(slots[4])
    return pack_bundle(lsu, v[0], v[1], v[2], scu, w0_extra)


def parse_mprog(text):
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
    progs = {}
    for fn in sorted(os.listdir(prog_dir)):
        if fn.endswith(".mprog"):
            name, bundles = parse_mprog(open(os.path.join(prog_dir, fn)).read())
            progs[name] = bundles
    total = max(DISPATCH[n] + len(progs[n]) for n in progs)
    image = [[0, 0, 0, 0, 0] for _ in range(total)]
    for name, bundles in progs.items():
        base = DISPATCH[name]
        nxt = min([u for u in DISPATCH.values() if u > base] + [total])
        if base + len(bundles) > nxt:
            raise ValueError(f"{name}: overflows next dispatch slot at uPC {nxt}")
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
