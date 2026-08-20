// =====================================================================
// File:        rtl/nvu/srf.sv
// Owner:       sean.hua
// Purpose:     scalar register file
// Depends on:  npe_pkg.sv
// Integration: into vcu.sv (zsaghir)
// Tested by:   via test_scu
// Tools:       verilator, cocotb, gtkwave
// =====================================================================
//
// The Scalar Register File (SRF) stores scalar values used by the NVU.
//
// Interface:
// - two combinational read ports
// - one synchronous write port
// - synchronous active-low reset
//
// =====================================================================

module srf 
    import npe_pkg::*;
#(
    parameter int REG_W = SREG_W,
    parameter int NREGS = NUM_SREGS,
    parameter int ADDR_W = $clog2(NREGS)
) (
    input logic clk,
    input logic rst_n,

    // Read port 0
    input logic [ADDR_W-1:0] raddr0,
    output logic signed [REG_W-1:0] rdata0,
    
    // Read port 1
    input logic [ADDR_W-1:0] raddr1,
    output logic signed [REG_W-1:0] rdata1,

    // Write port
    input logic wen,
    input logic [ADDR_W-1:0] waddr,
    input logic signed [REG_W-1:0] wdata
);

    // Scalar register storage
    logic signed [REG_W-1:0] regs [NREGS];

    // Combinational read ports
    // Reads update immediately when raddr0/raddr1 change
    assign rdata0 = regs[raddr0];
    assign rdata1 = regs[raddr1];

    // Sequential behaviour
    always_ff @(posedge clk) begin
        // Clear all scalar registers on reset
        if (!rst_n) begin
            for (int i = 0; i < NREGS; i++) begin
                regs[i] <= '0;
            end
        // Write wdata into regs[waddr] when wen is high
        end else if (wen) begin
            regs[waddr] <= wdata;
        end
    end
endmodule
