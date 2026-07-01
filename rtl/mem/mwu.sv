// =====================================================================
// File:        rtl/mem/mwu.sv
// Owner:       j782yang
// Purpose:     memory write unit (paper 5.2): copies STORE tiles from NMEM
//              to external memory, BUS_ELEMS elements per cycle
// Depends on:  npe_pkg.sv
// Integration: commanded by the ICU (STORE); reads nmem through arbiter,
//              writes ext_mem_model
// Tested by:   e2e (final result writeback)
// Tools:       verilator, cocotb
// =====================================================================
//
// STORE semantics (isa_spec 3.1): flat copy of dim_m * dim_n elements.
// v1 sources from NMEM only — the compiler always lands final tensors in
// NMEM before a STORE (MMEM-source stores are unused by the encoder program).

module mwu
  import npe_pkg::*;
(
    input  logic                      clk,
    input  logic                      rst_n,
    input  logic                      cmd_valid,
    output logic                      cmd_ready,
    input  logic [29:0]               src_addr,     // NMEM element address
    input  logic [EXT_AW-1:0]         dst_addr,
    input  logic [31:0]               count,
    output logic                      done,
    // NMEM bus read port (through arbiter)
    output logic                      nmem_req,
    output logic [NMEM_AW-1:0]        nmem_base,
    input  logic signed [ELEM_W-1:0]  nmem_rdata [BUS_ELEMS],
    // external memory write port
    output logic                      ext_we,
    output logic [EXT_AW-1:0]         ext_wr_base,
    output logic [BUS_ELEMS-1:0]      ext_lane_en,
    output logic signed [ELEM_W-1:0]  ext_wdata [BUS_ELEMS]
);

    typedef enum logic [1:0] {IDLE, COPY, FIN} st_e;
    st_e st;
    logic [31:0] remaining;
    logic [NMEM_AW-1:0] src_cur;
    logic [EXT_AW-1:0]  dst_cur;

    assign cmd_ready = (st == IDLE);
    assign nmem_req  = (st == COPY);
    assign nmem_base = src_cur;
    assign ext_wr_base = dst_cur;

    always_comb begin
        ext_we = (st == COPY);
        for (int i = 0; i < BUS_ELEMS; i++) begin
            ext_wdata[i]   = nmem_rdata[i];
            ext_lane_en[i] = (32'(i) < remaining);
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= IDLE; done <= 1'b0; remaining <= '0; src_cur <= '0; dst_cur <= '0;
        end else begin
            done <= 1'b0;
            unique case (st)
                IDLE: if (cmd_valid) begin
                    src_cur <= NMEM_AW'(src_addr); dst_cur <= dst_addr;
                    remaining <= count;
                    st <= (count == 0) ? FIN : COPY;
                end
                COPY: begin
                    if (remaining <= 32'(BUS_ELEMS)) begin
                        remaining <= '0;
                        st <= FIN;
                    end else begin
                        remaining <= remaining - 32'(BUS_ELEMS);
                        src_cur <= src_cur + NMEM_AW'(BUS_ELEMS);
                        dst_cur <= dst_cur + EXT_AW'(BUS_ELEMS);
                    end
                end
                FIN: begin done <= 1'b1; st <= IDLE; end
                default: st <= IDLE;
            endcase
        end
    end

endmodule
