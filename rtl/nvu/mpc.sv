// =====================================================================
// File:        rtl/nvu/mpc.sv
// Owner:       zsaghir
// Purpose:     microprogram controller (decode -> VLIW bundles)
// Depends on:  docs/microprog_spec.md, microasm.py (golden bundle format)
// Integration: drives NVU; ICU interface matches icu.sv nvu_* ports
// Tested by:   integration L7/L8
// Tools:       verilator, cocotb, gtkwave
// =====================================================================
//
//   One bundle = 5 x 32-bit words, loaded from nvu_prog.hex via $readmemh.
//   MPC reads words [uPC*5 .. uPC*5+4] each cycle.
//
//   Bundle word layout (matches microasm.py pack_bundle exactly):
//
//   W0 [31]     HALT flag
//   W0 [23]     SKIP_IF_NO_RESIDUAL (skip this bundle when !residual_en)
//   W0 [22:20]  region select (0=@s0 1=@s1 2=@dst 3=@prm 4=@prm2)
//   W0 [19:8]   LSU slot (12 bits)
//   W0 [7:0]    SCU[23:16]
//   W1 [31:16]  SCU[15:0]
//   W1 [15:0]   VCU0[31:16]
//   W2 [31:16]  VCU0[15:0]
//   W2 [15:0]   VCU1[31:16]
//   W3 [31:16]  VCU1[15:0]
//   W3 [15:0]   VCU2[31:16]
//   W4 [15:0]   VCU2[15:0]
//
//   LSU slot (12b, W0[19:8]):
//     [0]     valid
//     [1]     load
//     [2]     store
//     [4:3]   mem_sel  (mem_id_e: MIB=1 MMEM=2 NMEM=3)
//     [9:5]   vrf_reg  (VRF index)
//     [11:10] rsvd
//
//   VCU slot (32b each):
//     [0]     valid
//     [4:1]   vcu_op
//     [6:5]   dtype   (not forwarded to current vcu.sv port set; reserved)
//     [11:7]  vs0
//     [16:12] vs1
//     [21:17] vd
//     [27:22] imm
//     [28]    scalar (vs1_is_scalar)
//     [31:29] rsvd
//
//   SCU slot (24b):
//     [0]     valid/start
//     [2:1]   scu_op  (SDIV=0 SMUL=1 SADD=2)
//     [6:3]   ss0
//     [10:7]  ss1
//     [14:11] sd
//     [20:15] shamt
//     [23:21] rsvd
//
//   Dispatch table (uPC offsets, matches microasm.py DISPATCH dict):
//     GELU=0  SOFTMAX=16  LAYERNORM=32  VADD=64  COPY=80
//
//   Execution model:
//     IDLE    -> accept NVU opcode from ICU, look up dispatch uPC, go RUNNING
//     RUNNING -> dispatch one bundle per cycle; advance uPC
//              -> stall (hold uPC, issue NOP bundle) while scu_busy
//              -> on HALT bundle, assert done, go IDLE
// =====================================================================

module mpc
    import npe_pkg::*;
#(
    parameter string PROG_FILE = "nvu_prog.hex"  // assembled by microasm.py
) (
    input  logic clk,
    input  logic rst_n,

    // ------------------------------------------------------------------
    // ICU interface -- matches icu.sv nvu_* output ports exactly
    //
    //   icu.sv drives:  nvu_valid, nvu_op[5:0], nvu_flags[7:0]
    //   icu.sv receives: nvu_ready, nvu_done
    //
    // Port names here use the icu_ prefix; the parent (nvu_top) connects:
    //   .icu_valid  (nvu_valid),
    //   .icu_op     (nvu_op),
    //   .icu_flags  (nvu_flags),
    //   .icu_ready  (nvu_ready),
    //   .mpc_done   (nvu_done)
    // ------------------------------------------------------------------
    input  logic [5:0]  icu_op,          // raw 6-bit opcode from ICU (nvu_op)
    input  logic        icu_valid,       // ICU has a valid NVU instruction
    output logic        icu_ready,       // MPC can accept a new instruction
    input  logic [7:0]  icu_flags,       // ISA flags byte from ICU (nvu_flags)
                                         // bit FLAG_RESIDUAL_EN = 4
    output logic        mpc_done,        // MPC finished executing microprogram

    // ------------------------------------------------------------------
    // LSU control (maps directly to lsu.sv req_* ports)
    // ------------------------------------------------------------------
    output logic        lsu_req_valid,
    output logic        lsu_req_load,
    output logic        lsu_req_store,
    output mem_id_e     lsu_mem_sel,
    output logic [4:0]  lsu_vrf_reg,    // which VRF register to load/store
    output logic [2:0]  lsu_region,     // address region (@s0/@s1/@dst/@prm/@prm2)
    input  logic        lsu_req_ready,  // backpressure from LSU

    // ------------------------------------------------------------------
    // VCU control (one slot per VCU instance)
    // Up to 3 VCU slots per bundle; nvu_top wires each to a vcu.sv
    // ------------------------------------------------------------------
    output logic        vcu0_valid,
    output logic [3:0]  vcu0_op,
    output logic [4:0]  vcu0_vs0,
    output logic [4:0]  vcu0_vs1,
    output logic [4:0]  vcu0_vd,
    output logic [5:0]  vcu0_imm,
    output logic        vcu0_scalar,

    output logic        vcu1_valid,
    output logic [3:0]  vcu1_op,
    output logic [4:0]  vcu1_vs0,
    output logic [4:0]  vcu1_vs1,
    output logic [4:0]  vcu1_vd,
    output logic [5:0]  vcu1_imm,
    output logic        vcu1_scalar,

    output logic        vcu2_valid,
    output logic [3:0]  vcu2_op,
    output logic [4:0]  vcu2_vs0,
    output logic [4:0]  vcu2_vs1,
    output logic [4:0]  vcu2_vd,
    output logic [5:0]  vcu2_imm,
    output logic        vcu2_scalar,

    // ------------------------------------------------------------------
    // SCU control (maps directly to scu.sv ports)
    // ------------------------------------------------------------------
    output logic        scu_start,
    output logic [1:0]  scu_op,
    output logic [3:0]  scu_ss0,        // SRF source index for a
    output logic [3:0]  scu_ss1,        // SRF source index for b
    output logic [3:0]  scu_sd,         // SRF destination index
    output logic [5:0]  scu_shamt,
    input  logic        scu_busy,       // SCU is mid-SDIV (MPC stalls)
    input  logic        scu_done        // SCU finished (1-cycle pulse)
);

    // ------------------------------------------------------------------
    // Internal: decode opcode_e from the raw 6-bit ICU field
    // and extract residual_en from the flags byte.
    // ------------------------------------------------------------------
    opcode_e icu_opcode;
    logic    residual_en;

    assign icu_opcode   = opcode_e'(icu_op);
    assign residual_en  = icu_flags[FLAG_RESIDUAL_EN];   // bit 4

    // ------------------------------------------------------------------
    // Microprogram memory: 5 words per bundle, PROG_DEPTH 32-bit words.
    // Loaded from the hex file assembled by microasm.py.
    // Size: PROG_DEPTH words covers ceil(80 + COPY_prog_len) bundles * 5.
    // ------------------------------------------------------------------
    logic [31:0] prog_mem [0:PROG_DEPTH-1];
    initial begin
        if (PROG_FILE != "") $readmemh(PROG_FILE, prog_mem);
    end

    // ------------------------------------------------------------------
    // Dispatch table: opcode -> starting uPC (bundle index).
    // Matches DISPATCH dict in microasm.py exactly.
    // ------------------------------------------------------------------
    function automatic logic [7:0] dispatch_upc(opcode_e op);
        case (op)
            OP_GELU:      return 8'd0;
            OP_SOFTMAX:   return 8'd16;
            OP_LAYERNORM: return 8'd32;
            OP_VADD:      return 8'd64;
            OP_COPY:      return 8'd80;
            default:      return 8'd0;
        endcase
    endfunction

    // ------------------------------------------------------------------
    // MPC state machine
    // ------------------------------------------------------------------
    typedef enum logic [1:0] {
        MPC_IDLE    = 2'd0,  // waiting for ICU instruction
        MPC_RUNNING = 2'd1,  // executing microprogram
        MPC_STALL   = 2'd2,  // waiting for SCU SDIV to complete
        MPC_DONE    = 2'd3   // one-cycle done pulse, then back to IDLE
    } mpc_state_e;

    mpc_state_e state_q;
    logic [7:0]  upc_q;          // microprogram counter (bundle index)
    logic        residual_q;     // latched RESIDUAL_EN from instruction

    // ------------------------------------------------------------------
    // Bundle fetch: read 5 words starting at word address upc_q * 5.
    // word_base needs enough bits: max uPC ~96, 96*5=480 < 512, 9 bits ok.
    // Use 11 bits to be safe against any future program growth.
    // ------------------------------------------------------------------
    logic [31:0] w0, w1, w2, w3, w4;
    logic [10:0] word_base;

    // upc * 5 = (upc << 2) + upc
    assign word_base = ({3'b000, upc_q} << 2) + {3'b000, upc_q};

    always_comb begin
        w0 = prog_mem[word_base + 11'd0];
        w1 = prog_mem[word_base + 11'd1];
        w2 = prog_mem[word_base + 11'd2];
        w3 = prog_mem[word_base + 11'd3];
        w4 = prog_mem[word_base + 11'd4];
    end

    // ------------------------------------------------------------------
    // Bundle field extraction (matches microasm.py pack_bundle exactly)
    // ------------------------------------------------------------------

    // W0 control flags
    logic       halt_flag;
    logic       skipres_flag;
    logic [2:0] region_sel;
    assign halt_flag    = w0[31];
    assign skipres_flag = w0[23];
    assign region_sel   = w0[22:20];

    // LSU slot: W0[19:8] (12 bits)
    logic [11:0] lsu_slot;
    assign lsu_slot = w0[19:8];

    logic       lsu_slot_valid;
    logic       lsu_slot_load;
    logic       lsu_slot_store;
    logic [1:0] lsu_slot_mem;
    logic [4:0] lsu_slot_vrf;
    assign lsu_slot_valid = lsu_slot[0];
    assign lsu_slot_load  = lsu_slot[1];
    assign lsu_slot_store = lsu_slot[2];
    assign lsu_slot_mem   = lsu_slot[4:3];   // 2-bit mem_id_e value
    assign lsu_slot_vrf   = lsu_slot[9:5];

    // SCU slot: W0[7:0] = SCU[23:16], W1[31:16] = SCU[15:0] -> 24 bits total
    logic [23:0] scu_slot;
    assign scu_slot = {w0[7:0], w1[31:16]};

    logic       scu_slot_valid;
    logic [1:0] scu_slot_op;
    logic [3:0] scu_slot_ss0;
    logic [3:0] scu_slot_ss1;
    logic [3:0] scu_slot_sd;
    logic [5:0] scu_slot_shamt;
    assign scu_slot_valid = scu_slot[0];
    assign scu_slot_op    = scu_slot[2:1];
    assign scu_slot_ss0   = scu_slot[6:3];
    assign scu_slot_ss1   = scu_slot[10:7];
    assign scu_slot_sd    = scu_slot[14:11];
    assign scu_slot_shamt = scu_slot[20:15];

    // VCU0: W1[15:0] = VCU0[31:16], W2[31:16] = VCU0[15:0] -> 32 bits
    logic [31:0] vcu0_slot;
    assign vcu0_slot = {w1[15:0], w2[31:16]};

    // VCU1: W2[15:0] = VCU1[31:16], W3[31:16] = VCU1[15:0] -> 32 bits
    logic [31:0] vcu1_slot;
    assign vcu1_slot = {w2[15:0], w3[31:16]};

    // VCU2: W3[15:0] = VCU2[31:16], W4[15:0] = VCU2[15:0] -> 32 bits
    logic [31:0] vcu2_slot;
    assign vcu2_slot = {w3[15:0], w4[15:0]};

    // VCU field extraction function (same encoding for all three slots).
    // enc_vcu layout (microasm.py):
    //   [0]     valid
    //   [4:1]   vcu_op
    //   [6:5]   dtype   (not currently forwarded; reserved for future use)
    //   [11:7]  vs0
    //   [16:12] vs1
    //   [21:17] vd
    //   [27:22] imm
    //   [28]    scalar
    //   [31:29] rsvd
    function automatic void decode_vcu_slot(
        input  logic [31:0] slot,
        output logic        v_valid,
        output logic [3:0]  v_op,
        output logic [4:0]  v_vs0,
        output logic [4:0]  v_vs1,
        output logic [4:0]  v_vd,
        output logic [5:0]  v_imm,
        output logic        v_scalar
    );
        v_valid  = slot[0];
        v_op     = slot[4:1];
        // slot[6:5] = dtype -- not forwarded to current vcu.sv interface
        v_vs0    = slot[11:7];
        v_vs1    = slot[16:12];
        v_vd     = slot[21:17];
        v_imm    = slot[27:22];
        v_scalar = slot[28];
    endfunction

    // ------------------------------------------------------------------
    // MPC FSM
    // ------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q    <= MPC_IDLE;
            upc_q      <= '0;
            residual_q <= 1'b0;
        end else begin
            case (state_q)

                MPC_IDLE: begin
                    if (icu_valid) begin
                        upc_q      <= dispatch_upc(icu_opcode);
                        residual_q <= residual_en;
                        state_q    <= MPC_RUNNING;
                    end
                end

                MPC_RUNNING: begin
                    if (halt_flag) begin
                        // HALT bundle seen -- signal done this cycle
                        state_q <= MPC_DONE;

                    end else if (skipres_flag && !residual_q) begin
                        // Conditional residual bundle: skip entirely
                        upc_q <= upc_q + 8'd1;

                    end else if (scu_slot_valid && (scu_slot_op == 2'd0)) begin
                        // SDIV detected -- start SCU this cycle (scu_start
                        // is driven from dispatch_active below), then stall
                        upc_q   <= upc_q + 8'd1;
                        state_q <= MPC_STALL;

                    end else if (!lsu_slot_valid || lsu_req_ready) begin
                        // Normal single-cycle bundle: advance when LSU is
                        // ready or the LSU slot is a NOP
                        upc_q <= upc_q + 8'd1;
                    end
                    // else: LSU not ready, hold upc_q (stall)
                end

                MPC_STALL: begin
                    if (scu_done) begin
                        // SCU finished -- resume execution
                        state_q <= MPC_RUNNING;
                    end
                    // else: keep stalling
                end

                MPC_DONE: begin
                    state_q <= MPC_IDLE;
                end

                default: state_q <= MPC_IDLE;

            endcase
        end
    end

    // ------------------------------------------------------------------
    // Output drive: dispatch slots to functional units.
    // Active only while in MPC_RUNNING and the current bundle is not HALT.
    // In IDLE / STALL / DONE all functional unit inputs are driven to zero.
    // ------------------------------------------------------------------
    logic dispatch_active;
    assign dispatch_active = (state_q == MPC_RUNNING) && !halt_flag;

    // ICU handshake
    assign icu_ready = (state_q == MPC_IDLE);
    assign mpc_done  = (state_q == MPC_DONE);

    // Helper: true when this bundle should be suppressed due to residual skip
    logic skip_bundle;
    assign skip_bundle = skipres_flag && !residual_q;

    // --- LSU ---
    always_comb begin
        lsu_req_valid = 1'b0;
        lsu_req_load  = 1'b0;
        lsu_req_store = 1'b0;
        // FIX: direct 2-bit cast -- lsu_slot_mem is already mem_id_e width;
        //      the previous code prepended a spurious zero bit making a 3-bit
        //      value which is an incorrect type for mem_id_e (2-bit enum).
        lsu_mem_sel   = mem_id_e'(lsu_slot_mem);
        lsu_vrf_reg   = '0;
        lsu_region    = '0;

        if (dispatch_active && lsu_slot_valid && !skip_bundle) begin
            lsu_req_valid = 1'b1;
            lsu_req_load  = lsu_slot_load;
            lsu_req_store = lsu_slot_store;
            lsu_mem_sel   = mem_id_e'(lsu_slot_mem);
            lsu_vrf_reg   = lsu_slot_vrf;
            lsu_region    = region_sel;
        end
    end

    // --- VCU0 ---
    always_comb begin
        logic v; logic [3:0] op; logic [4:0] s0, s1, d; logic [5:0] i; logic sc;
        decode_vcu_slot(vcu0_slot, v, op, s0, s1, d, i, sc);
        vcu0_valid  = dispatch_active && v && !skip_bundle;
        vcu0_op     = op;
        vcu0_vs0    = s0;
        vcu0_vs1    = s1;
        vcu0_vd     = d;
        vcu0_imm    = i;
        vcu0_scalar = sc;
    end

    // --- VCU1 ---
    always_comb begin
        logic v; logic [3:0] op; logic [4:0] s0, s1, d; logic [5:0] i; logic sc;
        decode_vcu_slot(vcu1_slot, v, op, s0, s1, d, i, sc);
        vcu1_valid  = dispatch_active && v && !skip_bundle;
        vcu1_op     = op;
        vcu1_vs0    = s0;
        vcu1_vs1    = s1;
        vcu1_vd     = d;
        vcu1_imm    = i;
        vcu1_scalar = sc;
    end

    // --- VCU2 ---
    always_comb begin
        logic v; logic [3:0] op; logic [4:0] s0, s1, d; logic [5:0] i; logic sc;
        decode_vcu_slot(vcu2_slot, v, op, s0, s1, d, i, sc);
        vcu2_valid  = dispatch_active && v && !skip_bundle;
        vcu2_op     = op;
        vcu2_vs0    = s0;
        vcu2_vs1    = s1;
        vcu2_vd     = d;
        vcu2_imm    = i;
        vcu2_scalar = sc;
    end

    // --- SCU ---
    // scu_start is asserted exactly on the cycle the SDIV bundle is dispatched
    // (state_q == MPC_RUNNING). It is NOT re-asserted in MPC_STALL because
    // dispatch_active is false there, preventing a double-start.
    always_comb begin
        scu_start = 1'b0;
        scu_op    = 2'd0;
        scu_ss0   = '0;
        scu_ss1   = '0;
        scu_sd    = '0;
        scu_shamt = '0;

        if (dispatch_active && scu_slot_valid && !skip_bundle) begin
            scu_start = 1'b1;
            scu_op    = scu_slot_op;
            scu_ss0   = scu_slot_ss0;
            scu_ss1   = scu_slot_ss1;
            scu_sd    = scu_slot_sd;
            scu_shamt = scu_slot_shamt;
        end
    end

endmodule