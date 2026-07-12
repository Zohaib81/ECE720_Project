# `sw/` — Software Model & Compiler

Software collateral for the NPE accelerator: the functional/performance simulator
(the "golden" reference the RTL is checked against), the PWL approximation math, and
the instruction compiler. Paper: *NPE: An FPGA-based Overlay Processor for NLP*,
Khan et al., FPGA '21.

## Layout
```
sw/
├── docs/
│   ├── isa_spec.md         # the NPE instruction set (the project-wide contract)
│   └── golden_format.md    # the e2e artifact contract (what the RTL tests load)
├── sim/                    # functional + performance model (the golden reference)
│   ├── config.py           # every parameter (mirrored by rtl/common/npe_pkg.sv)
│   ├── fixed_point.py      # quantize / requantize / saturate (hardware numerics)
│   ├── pwl.py              # non-uniform PWL: float knot generation (Algorithm 1)
│   ├── pwl_fixed.py        # bit-exact fixed-point PWL (the RTL pwl_unit spec)
│   ├── gen_knot_tables.py  # freezes tables/{gelu,exp,rsqrt}.hex ($readmemh source)
│   ├── mmu_model.py        # per-op MMU golden (matmul + stage-5 quantize)
│   ├── nvu_model.py        # per-op NVU golden (microprogram-exact integer math)
│   ├── bert_ref.py         # FP32 encoder reference (synthetic or HuggingFace)
│   ├── bert_ref_fixed.py   # THE golden: the encoder as the NPE executes it
│   ├── perf_model.py       # analytical cycles (paper tables + predict_rtl_cycles)
│   └── tests/              # 59 pytest checks incl. the compiler-artifact suite
└── compiler/
    ├── isa.py              # ISA mirror: opcodes + 256-bit instruction encoding
    ├── microasm.py         # micro-assembler: .mprog -> nvu_prog.hex (MPC image)
    ├── microprograms/      # gelu / softmax / layernorm / vadd / copy
    ├── assembler.py        # instruction list <-> program.hex (+ disassembly)
    ├── encoder_program.py  # full single-encoder build: program + EXT image +
    │                       #   golden tensors + manifest (golden_format.md)
    └── build/              # committed seq-16 artifacts the RTL tests load
```

## Setup
```bash
python -m venv .venv && source .venv/bin/activate
pip install numpy pytest
```

## Reproduce
```bash
cd sw
python -m pytest sim/tests -q            # full software suite (59 tests)
python sim/gen_knot_tables.py            # refreeze the PWL coefficient tables
python compiler/microasm.py              # assemble the NVU microprogram image
python compiler/encoder_program.py --seq 16   # rebuild all e2e artifacts:
                                              # program.hex/.dis, ext_mem.hex,
                                              # golden.npz, manifest.json
```

## Notes
- `sim/config.py` is the single source of truth for numeric parameters; the RTL
  package `rtl/common/npe_pkg.sv` mirrors it. Change numbers here first.
- The opcode values in `compiler/isa.py` must match `rtl/common/npe_pkg.sv` and the
  decode in `rtl/mem/icu.sv`. See `sw/docs/isa_spec.md` §5 for the four mirrors.
- `nvu_model.py` and `compiler/microprograms/*.mprog` are two renderings of the
  same algorithms — change one, change the other (test_models + test_compiler
  enforce consistency from the software side; testing/integration/test_nvu_funcs
  is the RTL-side arbiter).
- `compiler/build/` is committed on purpose: the RTL integration/e2e tests load
  these exact artifacts, and reviewers can diff golden changes. Regenerating is
  one command (above) and is deterministic (enforced by test_compiler).
