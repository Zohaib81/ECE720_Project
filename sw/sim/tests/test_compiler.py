# =====================================================================
# File:        sw/sim/tests/test_compiler.py
# Owner:       akhatgar
# Purpose:     end-to-end checks on the compiler pipeline — the encoder
#              program builds, decodes, is deterministic, and its artifacts
#              satisfy the e2e contract in sw/docs/golden_format.md
# Depends on:  sw/compiler/{isa,assembler,microasm,encoder_program}.py
# Tools:       pytest, numpy
# =====================================================================
"""Run from sw/:  python -m pytest sim/tests -q"""
import json
import os
import sys

import numpy as np
import pytest

_HERE = os.path.dirname(os.path.abspath(__file__))
_SW = os.path.dirname(os.path.dirname(_HERE))
sys.path.insert(0, os.path.join(_SW, "compiler"))
sys.path.insert(0, os.path.join(_SW, "sim"))

import isa            # noqa: E402
import assembler      # noqa: E402
import microasm       # noqa: E402
import encoder_program  # noqa: E402


SEQ = 16   # smallest legal build: seq_len must be a multiple of the MMU K-chunk


@pytest.fixture(scope="module")
def built(tmp_path_factory):
    out = tmp_path_factory.mktemp("build_seq16")
    encoder_program.build(seq_len=SEQ, source="synthetic", seed=0, out_dir=str(out))
    return str(out)


def test_program_decodes_and_is_well_formed(built):
    """program.hex: 8 words/instr, round-trips through the ISA, starts with a
    LOAD, ends with HALT, and only uses defined opcodes."""
    lines = [l.strip() for l in open(os.path.join(built, "program.hex")) if l.strip()]
    assert len(lines) % 8 == 0, "program.hex must be 8 words per instruction"
    instrs = assembler.read_hex(os.path.join(built, "program.hex"))
    assert instrs[0].op == isa.Op.LOAD, "program must begin by staging inputs"
    assert instrs[-1].op == isa.Op.HALT, "program must terminate with HALT"
    for ins in instrs:
        assert ins.op in isa.Op, f"undefined opcode {ins.op}"
        # every instruction survives an encode<->decode round trip
        assert isa.Instr.decode(ins.encode()) == ins


def test_program_covers_the_encoder_op_mix(built):
    """The single-encoder program must contain every engine's work: matmuls,
    all three nonlinearities, staging copies, loads and stores."""
    instrs = assembler.read_hex(os.path.join(built, "program.hex"))
    ops = [i.op for i in instrs]
    for needed in (isa.Op.MATMUL, isa.Op.SOFTMAX, isa.Op.LAYERNORM,
                   isa.Op.GELU, isa.Op.COPY, isa.Op.LOAD, isa.Op.STORE):
        assert needed in ops, f"missing {needed.name} in encoder program"
    # attention runs per head: one softmax per head
    assert ops.count(isa.Op.SOFTMAX) == 12, "expected one SOFTMAX per head"
    assert ops.count(isa.Op.LAYERNORM) == 2, "expected two LAYERNORMs"
    assert ops.count(isa.Op.GELU) == 1, "expected one GELU (FFN)"


def test_manifest_and_golden_agree(built):
    """manifest.json regions and golden.npz tensors satisfy the e2e contract:
    named regions exist, fit inside the EXT image, and golden shapes match."""
    man = json.load(open(os.path.join(built, "manifest.json")))
    gold = np.load(os.path.join(built, "golden.npz"))
    ext_lines = sum(1 for l in open(os.path.join(built, "ext_mem.hex")) if l.strip())
    assert man["seq_len"] == SEQ
    for key in ("X1_out", "X3_out"):
        assert key in man["ext"], f"manifest ext map missing {key}"
        addr, count = man["ext"][key]["addr"], man["ext"][key]["count"]
        assert count == SEQ * 768
        assert addr + count <= ext_lines, f"{key} region outside EXT image"
    for t in ("X1", "X3", "O", "Hact"):
        assert t in gold, f"golden.npz missing {t}"
    assert gold["X1"].shape == (SEQ, 768)
    assert gold["X3"].shape == (SEQ, 768)
    assert gold["X1"].dtype.kind in "iu" and gold["X3"].dtype.kind in "iu", \
        "golden tensors must be integer Q8.8 codes"


def test_nvu_prog_image_matches_dispatch():
    """The microprogram image assembles from source: 5 words per bundle, every
    dispatch slot occupied, and each program fits before the next slot."""
    pdir = os.path.join(_SW, "compiler", "microprograms")
    words, progs = microasm.assemble_dir(pdir)
    assert len(words) % microasm.WORDS_PER_BUNDLE == 0
    n_bundles = len(words) // microasm.WORDS_PER_BUNDLE
    assert n_bundles > max(microasm.DISPATCH.values())
    assert set(progs) == set(microasm.DISPATCH), "every ISA NVU op has a program"
    for name, bundles in progs.items():
        base = microasm.DISPATCH[name]
        nxt = min([u for u in microasm.DISPATCH.values() if u > base] + [n_bundles])
        assert base + len(bundles) <= nxt, f"{name} overflows its dispatch slot"
        # last bundle of every program is the HALT guard
        assert bundles[-1][0] >> 31 == 1, f"{name} missing HALT terminator"


def test_build_is_deterministic(tmp_path):
    """Two builds with the same seed produce identical instruction streams and
    golden tensors (required for reproducible RTL runs)."""
    a, b = tmp_path / "a", tmp_path / "b"
    encoder_program.build(seq_len=SEQ, source="synthetic", seed=0, out_dir=str(a))
    encoder_program.build(seq_len=SEQ, source="synthetic", seed=0, out_dir=str(b))
    assert open(a / "program.hex").read() == open(b / "program.hex").read()
    ga, gb = np.load(a / "golden.npz"), np.load(b / "golden.npz")
    for k in ga.files:
        assert np.array_equal(ga[k], gb[k]), f"golden {k} not deterministic"
