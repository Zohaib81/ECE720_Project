# End-to-End NPE Bring-Up

This folder is for the end-to-end RTL test flow. 

The goal is to run the compiled BERT encoder program on `npe_top`, run until the program reaches `HALT` (until the design finishes), and compare RTL output against the software golden reference.

## Generated artifacts

Before running the end-to-end RTL test, the software/compiler is expected to generate the following files under:

```text
sw/compiler/build/
```

Expected artifacts:

- `program.hex` — main instruction program for the ICU --> tells the top-level processor what operations to run
- `ext_mem.hex` — initial contents of the external memory --> stores model data (input, weights, biases, parameters)
- `nvu_prog.hex` — NVU microprogram for nonlinear/vector operations --> detailed instructions for the NVU/MPC
- `golden.npz` — expected output tensors from the software golden model
- `manifest.json` — metadata that contains tensor addresses, sizes, sequence length, and run settings

Not all files exist during Week 5:
- `microasm.py` already exists under `sw/compiler/`
- The NVU microprogram files are under `sw/compiler/microprograms/`
- `encoder_program.py` has not been added yet in Week 5. It is expected to be added during the Week 6 compiler/e2e bring-up.

The full end-to-end artifacts are expected to be generated during Week 6 once the compiler scripts and end-to-end test setup are ready, using the commands below.


## How to generate the files

From the repository root:

```bash
cd sw
python3 compiler/microasm.py
python3 compiler/encoder_program.py --seq 16
```

## What `microasm.py` does

`microasm.py` is the NVU microprogram assembler.

It takes human-readable NVU microprogram files from:

```text
sw/compiler/microprograms/
```

Examples:

- `gelu.mprog`
- `softmax.mprog`
- `layernorm.mprog`
- `vadd.mprog`
- `copy.mprog`

The assembler converts these microprogram files into a `.hex` file that the RTL NVU/MPC can load.

Expected output:

- `nvu_prog.hex`

## What `encoder_program.py` does

`encoder_program.py` is expected to generate the main end-to-end encoder artifacts.

For example:

```bash
python3 compiler/encoder_program.py --seq 16
```

is expected to generate files such as:

- `program.hex`
- `ext_mem.hex`
- `golden.npz`
- `manifest.json`

These files are used by the end-to-end RTL test.

## Planned simulation flow

The planned end-to-end simulation flow is:

1. Load `ext_mem.hex` into the external memory model.
2. Load `program.hex` into the ICU/program memory.
3. Load `nvu_prog.hex` into the NVU microprogram controller.
4. Start `npe_top`.
5. Run the RTL simulation until `npe_top` reaches `HALT`.
6. Use debug ports to read output regions listed in `manifest.json` (such as `X1_out` and `X3_out`).
7. Compare the RTL outputs against `golden.npz`.
8. Record the cycle count and compare it with the software performance model.

## Planned run command

Once the Week 6/7 end-to-end files are added, the planned command is:

```bash
cd testing/e2e
make SEQ=16
```
