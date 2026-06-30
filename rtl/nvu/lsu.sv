// =====================================================================
// File:        rtl/nvu/lsu.sv
// Owner:       sean.hua
// Purpose:     NVU load/store unit for VRWIDTH vector transfers
// Depends on:  npe_pkg.sv, handshake_if.sv
// Integration: inside NVU; routes vector-width data between MMEM/NMEM/MIB
// Tested by:   testing/unit/test_lsu.py or NVU integration tests
// Tools:       verilator, cocotb, gtkwave
// =====================================================================
//
// The Load/Store Unit (LSU) routes one VRWIDTH-wide vector packet per request.
//
// Supported routes from interfaces.md:
//
//   Loads:
//     MMEM -> LSU
//     NMEM -> LSU
//
//   Stores:
//     LSU -> MIB
//     LSU -> NMEM
//
// Notes:
// - Data is packed VRWIDTH bits. Assuming lane packing/unpacking is handled outside the LSU
// - This first version implements contiguous vector transfers only.
// - Strided/indexed access and data permutation are left for later integration.
// - LSU does not generate addresses in this version. Address sequencing is
//   assumed to be handled by the memory/control fabric.
// =====================================================================

module lsu
    import npe_pkg::*;
#(
    parameter int DATA_W = VRWIDTH
) (
    input  logic clk,
    input  logic rst_n,

    // Request/control side, driven by MPC or NVU control
    input  logic  req_valid,
    output logic  req_ready,

    input  logic  req_load,
    input  logic  req_store,

    input  mem_id_e mem_sel,

    // NVU-side store/load data
    input  logic [DATA_W-1:0] store_data,

    output logic [DATA_W-1:0] load_data,
    output logic              load_valid,
    input  logic              load_ready,

    // Producer/consumer interfaces
    handshake_if.consumer mmem_to_lsu_if, // MMEM --> LSU
    handshake_if.consumer nmem_to_lsu_if, // NMEM --> LSU
    handshake_if.producer lsu_to_mib_if, // LSU --> MIB
    handshake_if.producer lsu_to_nmem_if // LSU --> NMEM
);

    // -----------------------------------------------------------------
    // Combinational ready/valid routing
    // -----------------------------------------------------------------
    always_comb begin
        // Defaults
        req_ready  = 1'b0;
        load_data  = '0;
        load_valid = 1'b0;

        mmem_to_lsu_if.ready = 1'b0; // LSU is consumer
        nmem_to_lsu_if.ready = 1'b0; // LSU is consumer

        lsu_to_mib_if.valid  = 1'b0; // LSU is producer
        lsu_to_mib_if.data   = '0; // LSU is producer

        lsu_to_nmem_if.valid = 1'b0; // LSU is producer
        lsu_to_nmem_if.data  = '0; // LSU is producer

        if (!rst_n) begin
            // Keep all outputs inactive during reset
            req_ready  = 1'b0;
            load_data  = '0;
            load_valid = 1'b0;

            mmem_to_lsu_if.ready = 1'b0;
            nmem_to_lsu_if.ready = 1'b0;

            lsu_to_mib_if.valid  = 1'b0;
            lsu_to_mib_if.data   = '0;

            lsu_to_nmem_if.valid = 1'b0;
            lsu_to_nmem_if.data  = '0;

        end else if (req_valid) begin

            // ---------------------------------------------------------
            // Load request
            // ---------------------------------------------------------
            if (req_load && !req_store) begin
                unique case (mem_sel)

                    // MMEM -> LSU -> NVU
                    MEM_MMEM: begin
                        load_data  = mmem_to_lsu_if.data;
                        load_valid = mmem_to_lsu_if.valid;

                        // Only accept from MMEM when the NVU side can accept
                        mmem_to_lsu_if.ready = load_ready;

                        // Request completes when source and destination handshake
                        req_ready = mmem_to_lsu_if.valid && load_ready;
                    end

                    // NMEM -> LSU -> NVU
                    MEM_NMEM: begin
                        load_data  = nmem_to_lsu_if.data;
                        load_valid = nmem_to_lsu_if.valid;

                        // Only accept from NMEM when the NVU side can accept
                        nmem_to_lsu_if.ready = load_ready;

                        // Request completes when source and destination handshake
                        req_ready = nmem_to_lsu_if.valid && load_ready;
                    end

                    // Unsupported load source
                    default: begin
                        req_ready  = 1'b1;
                        load_data  = '0;
                        load_valid = 1'b0;
                    end
                endcase

            // ---------------------------------------------------------
            // Store request
            // ---------------------------------------------------------
            end else if (req_store && !req_load) begin
                unique case (mem_sel)

                    // NVU -> LSU -> MIB
                    MEM_MIB: begin
                        lsu_to_mib_if.data  = store_data;
                        lsu_to_mib_if.valid = req_valid;

                        // Request completes when MIB accepts the packet
                        req_ready = lsu_to_mib_if.ready;
                    end

                    // NVU -> LSU -> NMEM
                    MEM_NMEM: begin
                        lsu_to_nmem_if.data  = store_data;
                        lsu_to_nmem_if.valid = req_valid;

                        // Request completes when NMEM accepts the packet
                        req_ready = lsu_to_nmem_if.ready;
                    end

                    // Unsupported store destination
                    default: begin
                        req_ready = 1'b1;
                    end
                endcase

            // ---------------------------------------------------------
            // Invalid request encoding
            // req_load and req_store should not both be high or both be low
            // when req_valid is asserted. Consume invalid request to avoid
            // deadlock.
            // ---------------------------------------------------------
            end else begin
                req_ready = 1'b1;
            end
        end
    end

endmodule
