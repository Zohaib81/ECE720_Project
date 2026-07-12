# =====================================================================
# File:        sw/compiler/assembler.py
# Owner:       akhatgar
# Purpose:     instruction list -> program.hex ($readmemh image for the ICU)
#              + disassembler for debugging
# Depends on:  isa.py
# Integration: rtl/mem/icu.sv loads the emitted image; 8 words/instruction
# Tested by:   sw/compiler/tests/test_assembler.py (round-trip)
# Tools:       python
# =====================================================================
from typing import List

from isa import Instr, Op, program_to_hex


def write_hex(instrs: List[Instr], path: str):
    with open(path, "w") as f:
        for line in program_to_hex(instrs):
            f.write(line + "\n")


def read_hex(path: str) -> List[Instr]:
    words = [int(l, 16) for l in open(path) if l.strip()]
    assert len(words) % 8 == 0, "program image must be 8 words per instruction"
    return [Instr.decode(words[i:i + 8]) for i in range(0, len(words), 8)]


def disassemble(instrs: List[Instr]) -> str:
    out = []
    for i, ins in enumerate(instrs):
        f = []
        for bit, name in ((1, "BIAS"), (2, "TRANS"), (4, "SCALE"), (8, "ACC"), (16, "RES")):
            if ins.flags & bit:
                f.append(name)
        out.append(f"{i:4d}: {Op(ins.op).name:10s} dst={ins.dst.mem.name}@{ins.dst.addr:#x} "
                   f"s0={ins.s0.mem.name}@{ins.s0.addr:#x} s1={ins.s1.mem.name}@{ins.s1.addr:#x} "
                   f"M={ins.M} N={ins.N} K={ins.K} imm={ins.imm:#x} {'|'.join(f)}")
    return "\n".join(out)
