<!--
File: docs/interfaces.md
Owner: zsaghir
Purpose: current command, streaming, and memory-port contracts for the NPE RTL
Depends on: rtl/common/npe_pkg.sv, rtl/common/handshake_if.sv
Integration: rtl/top/npe_top.sv, rtl/mem/icu.sv, rtl/mem/{mru,mwu,mib,mmem,nmem}.sv,
             rtl/mmu/mmu_top.sv, rtl/nvu/{nvu_top,mpc,lsu,vcu,pwl_unit}.sv
Tested by: unit, integration, and encoder end-to-end Cocotb tests
Tools: Verilator, Cocotb
-->

# Module Interface Contract

The current NPE RTL uses different interface styles for different jobs rather
than forcing every boundary through one generic protocol:

1. **Long-running command interfaces** use `valid/ready` to accept one decoded
   command and a later one-cycle `done` pulse to retire it.
2. **Streaming interfaces** use `handshake_if` for packet transfers inside the
   NVU.
3. **Scratchpad/external-memory interfaces** use explicit address, data,
   write-enable, and optional lane-enable signals.

The current top-level implementation is intentionally **in order**. The ICU
dispatches one coarse-grained instruction, waits for the selected engine to
finish, then retires that instruction before issuing the next one.

## Shared Widths

The shared widths come from `npe_pkg.sv`.

| Parameter | Meaning | Current value |
|---|---|---:|
| `ELEM_W` | Stored/vector element width | 16 bits |
| `BUS_ELEMS` | Elements per external-memory beat | 8 |
| `BUS_ELEMS * ELEM_W` | External-memory beat width | 128 bits |
| `VRWIDTH` | NVU vector width | 512 bits |
| `LANES` | 16-bit elements per vector | 32 |
| `NUM_VREGS` | Vector registers | 32 |
| `SREG_W` | Scalar register width | 64 bits |
| `NUM_SREGS` | Scalar registers | 16 |
| `MACS_PER_PE` | MMU MAC lanes per PE | 16 |
| `NUM_PE_PAPER` | MMU PE count for synthesis/paper-scale RTL | 128 |
| `NUM_PE_SIM` | Reduced MMU PE count when `SIM` is defined | 16 |

One 512-bit NVU vector therefore corresponds to four 128-bit external-memory
beats.

---

## Ready-Valid Handshake Protocol

`handshake_if.sv` is used for packet-style transfers inside the NVU.

```systemverilog
interface handshake_if #(
  parameter int DATA_WIDTH = 512
)(
  input logic clk,
  input logic rst_n
);
  logic [DATA_WIDTH-1:0] data;
  logic                  valid;
  logic                  ready;

  modport producer (
    output data,
    output valid,
    input  ready,
    input  clk,
    input  rst_n
  );

  modport consumer (
    input  data,
    input  valid,
    output ready,
    input  clk,
    input  rst_n
  );
endinterface
```

### Key Rules

- The producer drives `valid` and `data`; the consumer drives `ready`.
- A transfer occurs only when `valid && ready`.
- Once `valid` is asserted, the producer must keep the packet stable until it
  is accepted.
- The consumer may assert `ready` before `valid`.
- Producers deassert `valid` during reset; data is ignored while `valid=0`.

The NVU uses this interface internally for the LSU memory streams and the
VCU/PWL datapath. The chip-level scratchpad interfaces themselves are explicit
memory ports, not `handshake_if` objects.

### Example (Producer-side)

```systemverilog
module sender #(
  parameter int DATA_WIDTH = 512
)(
  input  logic                  i_valid,
  output logic                  i_ready,
  input  logic [DATA_WIDTH-1:0] i_data,
  handshake_if.producer         out_if
);

  assign i_ready = !out_if.valid || out_if.ready;

  always_ff @(posedge out_if.clk or negedge out_if.rst_n) begin
    if (!out_if.rst_n) begin
      out_if.valid <= 1'b0;
      out_if.data  <= '0;
    end else if (i_ready) begin
      out_if.valid <= i_valid;
      if (i_valid)
        out_if.data <= i_data;
    end
  end

endmodule
```

---

## Command Interfaces

The 256-bit ISA instruction is stored and decoded inside the ICU. The ICU does
**not** forward the packed `instr_t` to every engine; it sends only the decoded
fields needed by that engine.

The command protocol is:

1. ICU presents command fields and asserts `*_valid`.
2. An idle engine asserts `*_ready`.
3. `valid && ready` accepts the command.
4. The engine performs its multi-cycle operation.
5. The engine pulses `*_done` for one cycle.
6. The ICU retires the instruction and advances to the next program entry.

| Producer | Consumer | Current decoded fields |
|---|---|---|
| ICU | MRU | source EXT address, destination address, destination memory, element count |
| ICU | MWU | source NMEM address, destination EXT address, element count |
| ICU | MMU | source-0/source-1/destination base addresses, `M/N/K`, flags, immediate |
| ICU | NVU | opcode, flags, source/destination memory IDs and base addresses, `M/N`, immediate |
| NVU top | MPC | opcode, flags, `M/N`, plus bundle issue/retirement handshake |

For NVU commands, `nvu_top.sv` retains the source/destination memories and base
addresses. The MPC uses the opcode, flags, and dimensions to select and iterate
the microprogram and returns per-bundle element/parameter offsets and a lane
mask.

---

## Data and Memory Boundaries

### External-memory path

The behavioral external-memory interface moves `BUS_ELEMS=8` elements per beat
(128 bits).

| Producer | Consumer | Data width | Control style |
|---|---|---:|---|
| External memory | MRU | 128 bits | combinational read base/data |
| MRU | MIB | 128 bits | `mib_we`, base, 8 lane enables |
| MRU + inline adapter | NMEM | 512 bits | four 128-bit beats aggregated before write |
| NMEM | MWU | 128 bits | combinational read base/data |
| MWU | External memory | 128 bits | `ext_we`, base, 8 lane enables |

The direct EXT→NMEM path is a project-specific extension used to preload
residuals and NVU parameters. The width adapter is inline logic in `npe_top.sv`,
not a separate architectural module.

### MIB / MMU path

MIB provides several purpose-built combinational read views.

| MIB view | Consumer | Width in `SIM` (`NUM_PE=16`) | Width for 128 PEs |
|---|---|---:|---:|
| A-row chunk | MMU | 256 bits | 256 bits |
| B operand grid | MMU | 4,096 bits | 32,768 bits |
| Bias vector | MMU | 256 bits | 2,048 bits |
| Contiguous vector view | NVU | 512 bits | 512 bits |

The NVU contiguous MIB read reuses the MMU grid read view while the MMU is idle.
This is safe in the current in-order implementation and avoids adding a
dedicated MIB read port.

### MMEM path

| Producer | Consumer | Width in `SIM` | Width for 128 PEs | Control |
|---|---|---:|---:|---|
| MMU | MMEM | 256 bits | 2,048 bits | synchronous write |
| MMEM | MMU accumulator | 256 bits | 2,048 bits | combinational read |
| MMEM | NVU | 512 bits | 512 bits | combinational vector read |

### NMEM / MIB vector path

| Producer | Consumer | Width | Control |
|---|---|---:|---|
| NMEM | NVU | 512 bits | combinational vector read |
| NVU | NMEM | 512 bits | whole-vector synchronous write |
| MIB | NVU | 512 bits | combinational contiguous read |
| NVU | MIB | 512 bits | whole-vector synchronous write |

MIB and NMEM do not expose per-lane enables on the NVU vector write ports.
`nvu_top.sv` therefore preserves inactive tail lanes during partial-vector
stores. The MPC generates a 32-bit `lane_mask` from `M`, `N`, the current row,
and the current chunk.

---

## NVU Internal Boundaries

The current NVU is microprogram-driven:

```text
ICU command
    |
    v
   MPC ---- decoded 160-bit bundle ----+
                                       |
                         +-------------+-------------+
                         |             |             |
                        LSU          VCU0/1/2       SCU
                         |             |             |
                    MMEM/MIB/NMEM    VRF/PWL        SRF
```

### MPC → NVU executor

The MPC presents one decoded bundle using:

- `bundle_issue`
- decoded LSU, VCU0, VCU1, VCU2, and SCU fields
- `elem_offset`
- `param_offset`
- `lane_mask`

`nvu_top.sv` accepts the bundle when `bundle_ready` is asserted and pulses
`bundle_done` after the bundle has retired.

Although the storage format is VLIW, the current executor intentionally
retire slots in dependency-safe order:

```text
load -> VCU0 -> VCU1 -> VCU2 -> SCU -> store
```

This lets one encoded bundle describe dependent work such as
`load / subtract / PWL exp / store`, but it is not a fully concurrent
five-slot implementation.

### VRF

The current VRF is:

```text
32 registers × 512 bits
8 logical combinational read ports
4 synchronous write ports
```

The ports provide enough logical addresses for the three VCU source pairs plus
LSU access. The current executor serializes ordinary writeback, even though the
VRF exposes four logical write ports.

### SRF

The architectural SRF is:

```text
16 registers × 64 bits
```

`nvu_top.sv` instantiates synchronized SRF replicas to obtain the read bandwidth
needed by three VCU slots and the SCU. Every replica receives the same write.

The MPC initializes selected scalar registers at row boundaries. Examples:

- softmax: running max, running exponential sum, and row length `N`;
- layer normalization: running sum, running variance sum, row length `N`, and
  epsilon.

### LSU

The LSU transfers one 512-bit vector per request.

Supported routes in the current datapath are:

```text
MMEM -> VRF
NMEM -> VRF
MIB  -> VRF   (direct MIB-load path in nvu_top)
VRF  -> MIB
VRF  -> NMEM
```

The active v1 path uses contiguous vectors. Strided/indexed accesses from the
paper are not implemented in the current LSU.

The internal LSU uses `req_valid/req_ready` for request completion and
`handshake_if` for MMEM/NMEM input and MIB/NMEM output streams. Because the
current behavioral memories provide combinational reads and always-available
synchronous writes, the memory-side source-valid and destination-ready signals
are tied high in `nvu_top.sv`.

### VCU ↔ PWL

Each VCU operates on one 512-bit vector containing 32 × 16-bit lanes. A VCU
nonlinear operation packs the 32 lanes into a 512-bit PWL stream. `nvu_top.sv`
then splits that stream into 32 independent 16-bit `pwl_unit` channels and
reassembles the results.

There are three VCU instances, so the current design instantiates:

```text
3 VCUs × 32 PWL lanes = 96 PWL units
```

Each PWL unit selects one of the GELU, EXP, or RSQRT coefficient tables.

---

## Boundaries Summary

| Producer | Consumer | Width / payload | Interface style |
|---|---|---|---|
| ICU | MRU | decoded LOAD command | `valid/ready` + `done` |
| ICU | MWU | decoded STORE command | `valid/ready` + `done` |
| ICU | MMU | decoded MATMUL command | `valid/ready` + `done` |
| ICU | NVU | decoded NVU command | `valid/ready` + `done` |
| External memory | MRU | 128-bit beat | explicit read port |
| MRU | MIB | 128-bit beat | explicit write port + lane enable |
| MRU/top adapter | NMEM | 512-bit vector | explicit write port |
| MIB | MMU | 256 / 4,096 / 32,768-bit read views | explicit combinational ports |
| MMU | MMEM | 256-bit (`SIM`) / 2,048-bit (128 PE) | explicit write port |
| MMEM | NVU LSU | 512-bit vector | internal `handshake_if` over explicit memory view |
| MIB | NVU | 512-bit vector | direct contiguous read path |
| NMEM | NVU LSU | 512-bit vector | internal `handshake_if` over explicit memory view |
| NVU LSU | MIB | 512-bit vector | internal `handshake_if` to explicit write port |
| NVU LSU | NMEM | 512-bit vector | internal `handshake_if` to explicit write port |
| NMEM | MWU | 128-bit beat | explicit read port |
| MWU | External memory | 128-bit beat | explicit write port + lane enable |
| MPC | NVU executor | decoded five-slot bundle | `bundle_issue/ready/done` |
| VCU | PWL array | 512 bits | `handshake_if` |
| PWL lane | VCU | 16 bits/lane | `handshake_if` |
