<!--
File: docs/architecture_overview.md
Owner: ALL — each writes their own section
Purpose: high-level architecture; each member documents their module
Depends on: -
Integration: -
Tested by: -
Tools: -
-->

# Architecture Overview

> Each member writes the section for their own module, in their own commit.

## 1. System (zsaghir)
TODO: block diagram summary (Fig 3 of the paper).

## 2. Software golden model (akhatgar)
TODO.

## 3. MMU + memory fabric (j782yang)
The MMU and memory-control fabric implement the paper's matrix-multiply
datapath and the buffer movement around it. The MMU is planned as a
parameterized PE array: each PE contains 16 MAC lanes followed by an adder
tree, and the full paper configuration is 128 PEs for 2048 multipliers. The
pipeline follows the paper's five stages: data selection, inner product, adder
tree reduction, accumulation, and quantization to 16-bit MMEM outputs.

The memory fabric follows Figure 3 of the paper. MRU stages external-memory
tiles into MIB, the MMU consumes MIB operands and writes MMEM results, the NVU
reads MMEM and can write data back through MIB or into NMEM, and MWU writes
final NMEM results back to external memory. The owned memory/control modules
are MIB, MMEM, NMEM, data permutation, arbitration, MRU, MWU, ICU, and a
deterministic external-memory model for simulation.

## 4. Nonlinear Vector Unit (zsaghir + sean.hua)
TODO.

## 5. Verification (guneet.matharu)
TODO.
