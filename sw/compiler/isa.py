# =====================================================================
# File:        sw/compiler/isa.py
# Owner:       akhatgar
# Purpose:     Python mirror of sw/docs/isa_spec.md — opcodes, fields, and
#              (en/de)coding of the 256-bit (8x32-word) instruction.
# Depends on:  sw/docs/isa_spec.md (the contract this mirrors)
# Integration: opcode values MUST equal the enum in rtl/common/npe_pkg.sv
#              (zsaghir) and the decode in rtl/mem/icu.sv (j782yang). The
#              simulator executes Instr objects; the assembler emits .to_hex().
# Tested by:   round-trip encode<->decode (see __main__ asserts; promote to
#              sw/compiler/tests/ later)
# Tools:       (pure Python)
# =====================================================================
"""Executable form of the NPE ISA. Keep in lockstep with sw/docs/isa_spec.md."""
from dataclasses import dataclass, field
from enum import IntEnum
from typing import List


class Op(IntEnum):
    NOP       = 0x00
    LOAD      = 0x01
    STORE     = 0x02
    MATMUL    = 0x10
    GELU      = 0x20
    SOFTMAX   = 0x21
    LAYERNORM = 0x22
    VADD      = 0x23
    COPY      = 0x24
    HALT      = 0x3F


class DType(IntEnum):
    INT8  = 0
    INT16 = 1
    INT32 = 2
    INT64 = 3


class Mem(IntEnum):
    EXT  = 0
    MIB  = 1
    MMEM = 2
    NMEM = 3


class Flag(IntEnum):
    """flags bit positions — see isa_spec §2.1"""
    BIAS_EN     = 1 << 0
    TRANSPOSE_B = 1 << 1
    SCALE_EN    = 1 << 2
    ACC_EN      = 1 << 3
    RESIDUAL_EN = 1 << 4


_MASK30 = (1 << 30) - 1
_MASK32 = (1 << 32) - 1


@dataclass
class Operand:
    """A tensor location: memory id + element base address. Packs to one 32-bit word."""
    mem: Mem = Mem.EXT
    addr: int = 0

    def pack(self) -> int:                      # [31:30]=mem, [29:0]=addr
        return ((int(self.mem) & 0x3) << 30) | (self.addr & _MASK30)

    @staticmethod
    def unpack(w: int) -> "Operand":
        return Operand(Mem((w >> 30) & 0x3), w & _MASK30)


@dataclass
class Instr:
    """One NPE instruction = 8 x 32-bit words (see isa_spec §2)."""
    op: Op
    dst: Operand = field(default_factory=Operand)
    s0: Operand = field(default_factory=Operand)
    s1: Operand = field(default_factory=Operand)
    M: int = 0
    N: int = 0
    K: int = 0
    dtype: DType = DType.INT16
    flags: int = 0
    imm: int = 0

    def encode(self) -> List[int]:
        w0 = ((int(self.op) & 0x3F) << 26) | ((int(self.dtype) & 0x3) << 24) | ((self.flags & 0xFF) << 16)
        return [
            w0,
            self.dst.pack(),
            self.s0.pack(),
            self.s1.pack(),
            self.M & _MASK32,
            self.N & _MASK32,
            self.K & _MASK32,
            self.imm & _MASK32,
        ]

    @staticmethod
    def decode(words: List[int]) -> "Instr":
        w0 = words[0]
        return Instr(
            op=Op((w0 >> 26) & 0x3F),
            dtype=DType((w0 >> 24) & 0x3),
            flags=(w0 >> 16) & 0xFF,
            dst=Operand.unpack(words[1]),
            s0=Operand.unpack(words[2]),
            s1=Operand.unpack(words[3]),
            M=words[4], N=words[5], K=words[6], imm=words[7],
        )

    def to_hex(self) -> List[str]:
        return [format(w & _MASK32, "08x") for w in self.encode()]


def program_to_hex(instrs: List[Instr]) -> List[str]:
    """Flatten instructions into $readmemh lines (8 words per instruction)."""
    out: List[str] = []
    for ins in instrs:
        out.extend(ins.to_hex())
    return out


if __name__ == "__main__":
    # Smoke test: build a couple of instructions and round-trip them.
    prog = [
        Instr(Op.LOAD, dst=Operand(Mem.MIB, 0x100), s0=Operand(Mem.EXT, 0x0),
              M=128, K=768, dtype=DType.INT16),
        Instr(Op.MATMUL, dst=Operand(Mem.MMEM, 0x200), s0=Operand(Mem.MIB, 0x100),
              s1=Operand(Mem.MIB, 0x4000), M=128, N=768, K=768,
              flags=Flag.BIAS_EN, imm=0x9000),
        Instr(Op.HALT),
    ]
    for ins in prog:
        assert Instr.decode(ins.encode()) == ins, "round-trip failed"
    print("round-trip OK; {} instructions -> {} hex words".format(
        len(prog), len(program_to_hex(prog))))
