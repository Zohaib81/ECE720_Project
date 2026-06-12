# Golden Artifact Format

`sw/compiler/encoder_program.py` emits everything the RTL run needs into
`sw/compiler/build/`:

| file | consumed by | contents |
|---|---|---|
| `program.hex` | `rtl/mem/icu.sv` | 8 x 32-bit words per instruction (isa_spec section 2) |
| `program.dis` | humans | readable disassembly of the same |
| `ext_mem.hex` | `rtl/mem/ext_mem_model.sv` | one 4-nibble hex word per int16 element |
| `nvu_prog.hex` | `rtl/nvu/mpc.sv` | microprogram image (microprog_spec.md) |
| `manifest.json` | tests | named address maps for EXT/MIB/MMEM/NMEM regions |
| `golden.npz` | tests | X1, X3, O, Hact int tensors (Q8.8 codes) |

Comparison contract: `testing/e2e/test_encoder.py` reads `manifest.json`,
peeks the `X1_out`/`X3_out` EXT regions through the debug port, and requires
**zero** mismatching elements vs `golden.npz`. The unit/integration layers use
the same convention with `testing/common/golden_compare.py` (atol in LSBs,
default 0).
