# `sw/` — Software Model & Compiler

Software collateral for the NPE accelerator: the functional/performance simulator
(the "golden" reference the RTL is checked against), the PWL approximation math, and
the instruction compiler. Paper: *NPE: An FPGA-based Overlay Processor for NLP*,
Khan et al., FPGA '21.

## Layout
```
sw/
├── docs/
│   └── isa_spec.md       # the NPE instruction set (the contract for the whole project)
├── sim/                  # functional + performance model (the golden reference)
│   ├── config.py         # every parameter (mirrored by rtl/common/npe_pkg.sv)
│   ├── fixed_point.py    # quantize / requantize / saturate (hardware numerics)
│   ├── pwl.py            # non-uniform PWL: knot generation + Algorithm-1 eval
│   └── tests/
│       ├── test_fixed_point.py
│       └── test_pwl.py
└── compiler/
    └── isa.py            # Python mirror of the ISA: opcodes + instruction encoding
```
(Further modules — `bert_ref.py`, `mmu_model.py`, `nvu_model.py`, `perf_model.py`,
the assembler, and the encoder program — land in subsequent weeks.)

## Setup
```bash
python -m venv .venv && source .venv/bin/activate
pip install numpy pytest          # transformers added when bert_ref.py lands
```

## Reproduce
```bash
cd sw
python -m pytest sim/tests -q     # PWL accuracy gate
python sim/pwl.py                 # report segments/error per nonlinearity
python compiler/isa.py            # instruction encode<->decode round-trip
```

## Notes
- `sim/config.py` is the single source of truth for numeric parameters; the RTL
  package `rtl/common/npe_pkg.sv` mirrors it. Change numbers here first.
- The opcode values in `compiler/isa.py` must match `rtl/common/npe_pkg.sv` and the
  decode in `rtl/mem/icu.sv`. See `sw/docs/isa_spec.md` §5 for the four mirrors.
