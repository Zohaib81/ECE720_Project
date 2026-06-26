<!--
File: docs/interfaces.md
Owner: zsaghir
Purpose: valid/ready signal contract for every module boundary
Depends on: -
Integration: -
Tested by: -
Tools: -
-->

# Module Interface Contract

The following document defines the boundaries in the NPE architecture, specifically, who the producers/consumers are and the `DATA_WIDTH` that is being sent. The document also outlines `handshake_if`, which is a valid/ready interface that each module can instantiate per boundary (can use input FIFOs as the consumer if necessary).

## Ready-Valid Handshake Protocol

All boudaries where data transmission occurs use a ready/valid interfaces:

- **Producer** outputs `valid` signal and `data`. Receives `ready` signal from **Consumer**.
- **Consumer** outputs `ready` signal. Receives `valid` signal and input `data` from **Producer**.

### Key Rules
- `valid` should only be asserted high when **Producer** module has a clean data value.
- `ready` should only be asserted high when **Consumer** has available space to receive `data` and the reception of `data` will not interrupt the **Consumer's** current computation.
- `valid` and `ready` must BOTH be high for data transmission (i.e., handshake is complete).

`handshake_if.sv` defines the interface that each module can instantiate to initiate this handshake, however, individual modules MUST drive `valid` and `ready` signals according to the **Key Rules** defined above:

```systemverilog
interface handshake_if # (
  parameter int DATA_WIDTH = 512
)(
  input logic clk,
  input logic rst_n
);
  logic [DATA_WIDTH-1:0] data;
  logic                  valid;
  logic                  ready;
 
  modport producer (output data, output valid, input ready, input clk, rst_n);
  modport consumer (input  data, input  valid, output ready, input clk, rst_n);
endinterface
```

Below is an example of how a module, either **Producer** or **Consumer** will integrate `handshake_if.sv`:

### Example (Producer-side)
```systemverilog
import npe_pkg::*;

module sender (
  handshake_if.producer out_if,
 
  input  logic                         i_valid,
  output logic                         o_ready,
  input  logic [out_if.DATA_WIDTH-1:0] i_data
);
 
  always_ff @(posedge out_if.clk) begin
    if (!out_if.rst_n) begin
      out_if.valid <= 1'b0;
      out_if.data  <= '0;
    end else if (o_ready) begin
      out_if.valid <= i_valid;
      if (i_valid) begin
        out_if.data <= i_data;
      end
    end
  end

  assign o_ready = !out_if.valid || out_if.ready;
 
endmodule
```

> **Consumer** will drive `i_valid` and `i_data` signals seen above using `handshake_if.sv`, designed in a similar way to the **Producer**.

## Boundaries

| Producer | Consumer | `DATA_WIDTH` |
|----------|----------|--------------|
| MRU      | MIB      | `ELEM_W` (16) |
| MIB      | MMU      | `NUM_PE` (128) * `MACS_PER_PE` (16) * `ELEM_W` (16) = 32768 |
| MMU      | MMEM     | `NUM_PE` (128) * `MMU_WIDTH` (16) = 2048 |
| MMEM     | LSU      | `VRWIDTH` (512) |
| LSU      | MIB      | `VRWIDTH` (512) |
| LSU      | NMEM     | `VRWIDTH` (512) |
| NMEM     | LSU      | `VRWIDTH` (512) |
| NMEM     | MWU      | `ELEM_W` (16) |
| ICU      | {MRU, MWU, MMU, MPC} | `$bits(instr_t)` (256) |

