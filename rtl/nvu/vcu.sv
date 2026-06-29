// =====================================================================
// File:        rtl/nvu/vcu.sv
// Owner:       zsaghir
// Purpose:     Vector Compute Unit — integrates vcu_alu, vcu_mult,
//              vcu_shift, vcu_reduce, vcu_permute, pwl_unit;
//              dispatches one micro-op per cycle per §6.5 and
//              microprog_spec.md §2.2.
// Depends on:  npe_pkg.sv, handshake_if.sv, microprog_spec.md,
//              vcu_alu.sv, vcu_mult.sv, vcu_shift.sv,
//              vcu_reduce.sv, vcu_permute.sv, pwl_unit.sv
// Integration: inside nvu_top.sv; driven by MPC VLIW bundle VCU slots.
//              VRF reads are presented as input ports (nvu_top wires
//              VRF read data here); VCU result is presented as output
//              ports (nvu_top wires back to VRF write port).
//              Scalar operand from SRF arrives as srf_rdata; scalar
//              result (from VREDSUM/VREDMAX) leaves on srf_wdata.
// Tested by:   testing/integration/test_nvu.py (L5 integration)
// Tools:       verilator, cocotb, gtkwave
// =====================================================================

module vcu
    import npe_pkg::*;
#(
    parameter int W     = MMEM_WIDTH,           // 16
    parameter int LANES = VRWIDTH / W,           // 32
    parameter int OW    = W + $clog2(LANES),     // 21  (reduce output)
    parameter int OUT_W = 2 * W,                 // 32  (mult output)
    parameter string GELU_FILE  = "gelu.hex",
    parameter string EXP_FILE   = "exp.hex",
    parameter string RSQRT_FILE = "rsqrt.hex"
) (
    input  logic clk,
    input  logic rst_n,

    // MPC control — one VLIW VCU slot per cycle
    input  logic        in_valid,
    input  logic [3:0]  vcu_op,
    input  logic [5:0]  imm,           // shift amount or fn_sel[1:0]
    input  logic        vs1_is_scalar, // 1 = broadcast srf_rdata to b lanes

    // Operand data (pre-fetched by nvu_top from VRF/SRF)
    input  logic signed [W-1:0]      vs0_data [LANES],   // source 0 vector
    input  logic signed [W-1:0]      vs1_data [LANES],   // source 1 vector
    input  logic signed [SREG_W-1:0] srf_rdata,          // scalar operand

    // Result outputs
    output logic signed [W-1:0]      vd_data  [LANES],   // vector result -> VRF
    output logic                     vd_valid,            // VRF write enable
    output logic signed [SREG_W-1:0] srf_wdata,          // scalar result -> SRF
    output logic                     srf_we,              // SRF write enable

    // PWL unit handshake interfaces (exposed so nvu_top can wire
    // the shared clk/rst through handshake_if instances)
    handshake_if.producer  pwl_x_if,   // VCU -> pwl_unit  (DATA_WIDTH=W)
    handshake_if.consumer  pwl_y_if    // pwl_unit -> VCU  (DATA_WIDTH=W)
);

    // ------------
    // VCU op codes
    // ------------
    localparam logic [3:0] VCU_NOP        = 4'h0;
    localparam logic [3:0] VCU_VADD       = 4'h1;
    localparam logic [3:0] VCU_VSUB       = 4'h2;
    localparam logic [3:0] VCU_VMIN       = 4'h3;
    localparam logic [3:0] VCU_VMAX       = 4'h4;
    localparam logic [3:0] VCU_VCMP       = 4'h5;
    localparam logic [3:0] VCU_VMUL       = 4'h6;
    localparam logic [3:0] VCU_VSHIFT     = 4'h7;
    localparam logic [3:0] VCU_VREDSUM    = 4'h8;
    localparam logic [3:0] VCU_VREDMAX    = 4'h9;
    localparam logic [3:0] VCU_VPERMUTE   = 4'hA;
    localparam logic [3:0] VCU_VNONLINEAR = 4'hB;

    // --------------
    // ALU op mapping
    // --------------
    localparam logic [2:0] ALU_ADD  = 3'd0;
    localparam logic [2:0] ALU_SUB  = 3'd1;
    localparam logic [2:0] ALU_MIN  = 3'd2;
    localparam logic [2:0] ALU_MAX  = 3'd3;
    localparam logic [2:0] ALU_EQ   = 3'd4;
    localparam logic [2:0] ALU_GT   = 3'd5;

    // -----------------------------------------------------------
    // Scalar broadcast: if vs1_is_scalar, fill all lanes with
    // srf_rdata[W-1:0] so sub-blocks see a uniform vector operand
    // -----------------------------------------------------------
    logic signed [W-1:0] b_lanes [LANES];

    always_comb begin
        for (int i = 0; i < LANES; i++) begin
            b_lanes[i] = vs1_is_scalar ? srf_rdata[W-1:0] : vs1_data[i];
        end
    end

    // ---------------------------------------------------------------
    // Sub-block enable signals (only the selected block is activated)
    // ---------------------------------------------------------------
    logic alu_valid, mult_valid, shift_valid,
          reduce_valid, permute_valid;

    always_comb begin
        alu_valid    = in_valid && (vcu_op inside {VCU_VADD, VCU_VSUB,
                                                   VCU_VMIN, VCU_VMAX,
                                                   VCU_VCMP});
        mult_valid   = in_valid && (vcu_op == VCU_VMUL);
        shift_valid  = in_valid && (vcu_op == VCU_VSHIFT);
        reduce_valid = in_valid && (vcu_op inside {VCU_VREDSUM, VCU_VREDMAX});
        permute_valid = in_valid && (vcu_op == VCU_VPERMUTE);
    end

    // -----------------
    // ALU opcode decode
    // -----------------
    logic [2:0] alu_op;
    always_comb begin
        case (vcu_op)
            VCU_VADD: alu_op = ALU_ADD;
            VCU_VSUB: alu_op = ALU_SUB;
            VCU_VMIN: alu_op = ALU_MIN;
            VCU_VMAX: alu_op = ALU_MAX;
            VCU_VCMP: alu_op = ALU_GT;  // signed compare: a > b
            default:  alu_op = ALU_ADD;
        endcase
    end

    // ---------------------
    // vcu_alu instantiation
    // ---------------------
    logic signed [W-1:0] alu_y [LANES];
    logic                alu_out_valid;

    vcu_alu #(.W(W), .LANES(LANES)) u_alu (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_valid (alu_valid),
        .op       (alu_op),
        .a        (vs0_data),
        .b        (b_lanes),
        .y        (alu_y),
        .out_valid(alu_out_valid)
    );

    // -------------------------------------------------------------------
    // vcu_mult instantiation
    // VMUL produces 2*W-bit results; saturated back to W before VRF write
    // -------------------------------------------------------------------
    logic signed [OUT_W-1:0] mult_y [LANES];
    logic                    mult_out_valid;

    vcu_mult #(.W(W), .LANES(LANES)) u_mult (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_valid (mult_valid),
        .a        (vs0_data),
        .b        (b_lanes),
        .y        (mult_y),
        .out_valid(mult_out_valid)
    );

    // Saturate 2*W mult result to W bits for VRF writeback
    logic signed [W-1:0] mult_sat [LANES];

    always_comb begin
        for (int i = 0; i < LANES; i++) begin
            if      (mult_y[i] > $signed({{(OUT_W-W){1'b0}}, 1'b0, {(W-1){1'b1}}}))
                mult_sat[i] = {1'b0, {(W-1){1'b1}}};   // max positive
            else if (mult_y[i] < $signed({{(OUT_W-W){1'b1}}, 1'b1, {(W-1){1'b0}}}))
                mult_sat[i] = {1'b1, {(W-1){1'b0}}};   // min negative
            else
                mult_sat[i] = mult_y[i][W-1:0];
        end
    end

    // -----------------------
    // vcu_shift instantiation
    // -----------------------
    logic signed [W-1:0] shift_y [LANES];
    logic                shift_out_valid;

    // imm[5:0] carries shamt; imm[0] unused for shift direction (always SRA)
    // MPC always uses VSHIFT for arithmetic right shift per microprog_spec
    vcu_shift #(.W(W), .LANES(LANES)) u_shift (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_valid (shift_valid),
        .op       (1'b1),               // 1 = SRA (arithmetic right shift)
        .shamt    (imm[$clog2(W)-1:0]),
        .vin      (vs0_data),
        .y        (shift_y),
        .out_valid(shift_out_valid)
    );

    // ------------------------
    // vcu_reduce instantiation
    // ------------------------
    logic signed [OW-1:0] reduce_out;
    logic                 reduce_out_valid;

    vcu_reduce #(.W(W), .LANES(LANES)) u_reduce (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_valid (reduce_valid),
        .op       (vcu_op == VCU_VREDMAX),  // 0=SUM 1=MAX
        .vin      (vs0_data),
        .out      (reduce_out),
        .out_valid(reduce_out_valid)
    );

    // -------------------------------------------------------
    // vcu_permute instantiation
    // imm[1:0] = op (ROTL/ROTR/REV); imm[5:2] = rotate amount
    // -------------------------------------------------------
    logic signed [W-1:0] permute_y [LANES];
    logic                permute_out_valid;

    vcu_permute #(.W(W), .LANES(LANES)) u_permute (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_valid (permute_valid),
        .op       (imm[1:0]),
        .amt      (imm[2 +: $clog2(LANES)]),
        .a        (vs0_data),
        .y        (permute_y),
        .out_valid(permute_out_valid)
    );

    // ---------------------------------------------------------------
    // pwl_unit instantiation (32 parallel lanes, each 16-bit element)
    // VNONLINEAR: VCU drives pwl_x_if; receives result on pwl_y_if
    // ---------------------------------------------------------------
    // Each lane gets its own pwl_unit but shares fn_sel and clk/rst.
    // nvu_top instantiates 32 pwl_unit instances and wires them to
    // pwl_x_if / pwl_y_if through lane slicing.


    // fn_sel from imm[1:0] for VNONLINEAR
    nlin_fns_e pwl_fn_sel;
    assign pwl_fn_sel = nlin_fns_e'(imm[1:0]);

    // Drive pwl_x_if when VNONLINEAR is active
    // pwl_x_if carries one full vector (VRWIDTH bits = all 32 lanes packed)
    assign pwl_x_if.data  = {>>{vs0_data}};  // pack array into flat bits
    assign pwl_x_if.valid = in_valid && (vcu_op == VCU_VNONLINEAR);

    // VCU always ready to accept PWL results (1-cycle registered below)
    assign pwl_y_if.ready = 1'b1;

    // ---------------------------------------------------------------
    // Result mux: select output from the active sub-block
    // All sub-blocks have 1-cycle latency -> latch op one cycle for mux
    // ---------------------------------------------------------------
    logic [3:0] op_q;       // registered op for output-stage mux
    logic       valid_q;    // registered in_valid

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            op_q    <= VCU_NOP;
            valid_q <= 1'b0;
        end else begin
            op_q    <= vcu_op;
            valid_q <= in_valid;
        end
    end

    // ---------------------------------------------------------------
    // VRF write port: vd_data / vd_valid
    // SRF write port: srf_wdata / srf_we
    // ---------------------------------------------------------------
    always_comb begin
        // Defaults
        vd_data   = '{default: '0};
        vd_valid  = 1'b0;
        srf_wdata = '0;
        srf_we    = 1'b0;

        case (op_q)
            VCU_VADD, VCU_VSUB,
            VCU_VMIN, VCU_VMAX,
            VCU_VCMP: begin
                vd_data  = alu_y;
                vd_valid = alu_out_valid;
            end

            VCU_VMUL: begin
                vd_data  = mult_sat;
                vd_valid = mult_out_valid;
            end

            VCU_VSHIFT: begin
                vd_data  = shift_y;
                vd_valid = shift_out_valid;
            end

            VCU_VREDSUM, VCU_VREDMAX: begin
                // Result is scalar -> SRF (sign-extend OW to SREG_W)
                srf_wdata = {{(SREG_W-OW){reduce_out[OW-1]}}, reduce_out};
                srf_we    = reduce_out_valid;
                vd_valid  = 1'b0;
            end

            VCU_VPERMUTE: begin
                vd_data  = permute_y;
                vd_valid = permute_out_valid;
            end

            VCU_VNONLINEAR: begin
                // PWL result arrives on pwl_y_if (already registered inside pwl_unit)
                // Unpack flat VRWIDTH bits back into LANES array
                for (int i = 0; i < LANES; i++) begin
                    vd_data[i] = pwl_y_if.data[i*W +: W];
                end
                vd_valid = pwl_y_if.valid;
            end

            default: begin
                vd_valid = 1'b0;
                srf_we   = 1'b0;
            end
        endcase
    end

endmodule
