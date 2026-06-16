// =====================================================================
// File:        rtl/nvu/scu.sv
// Owner:       sean.hua
// Purpose:     scalar compute unit - SDIV/SMUL/SADD (paper section 6.6)
// Depends on:  npe_pkg.sv
// Integration: inside vcu.sv, driven by MPC's scalar micro-ops
// Tested by:   testing/unit/test_scu.py
// Tools:       verilator, cocotb, gtkwave
// =====================================================================
//
// The Scalar Compute Unit (SCU) performs scalar arithmetic operations required by
// nonlinear NVU kernels such as softmax and layer normalization.
//
// Supported operations:
//
//   SDIV:
//       out = (1 << 23) / a
//
//       Computes a fixed-point reciprocal using restoring division.
//       The numerator is fixed to 2^23 (Q23 format representation of 1.0).
//       Division is multi-cycle: one quotient bit is generated per cycle
//       starting from the MSB (bit 23) --> 24 cycles
//
//   SMUL:
//       out = sat32(round_half_up((a * b) / 2^shamt))
//
//       Performs fixed-point scalar multiplication using:
//         - 64-bit intermediate multiply
//         - round-half-up scaling
//         - arithmetic right shift
//         - signed 32-bit saturation
//
//   SADD:
//       out = a + b
//
// Handshake behaviour:
//   - start begins a new operation when busy == 0
//   - done pulses high for one cycle when result is ready
//   - SDIV asserts busy while division is in progress

module scu 
    import npe_pkg::*;
#(  
    // npe_pkg will override SREG_W when it is added
    parameter int SREG_W = 32
)(
    input logic clk,
    input logic rst_n,
    input logic start,
    input logic [1:0] op, // 0=SDIV 1=SMUL 2=SADD
    input logic signed [SREG_W-1:0] a,
    input logic signed [SREG_W-1:0] b, 
    input logic [5:0] shamt,
    output logic signed [SREG_W-1:0] out,
    output logic busy,
    output logic done // 1-cycle pulse
);

    // Operation encodings
    localparam logic [1:0] OP_SDIV = 2'd0;
    localparam logic [1:0] OP_SMUL = 2'd1;
    localparam logic [1:0] OP_SADD = 2'd2;

    // Divider state (numerator is fixed: 1 << 23)
    logic [4:0] bit_cnt; // Current quotient bit being generated
    logic [31:0] rem; // Current remainder register
    logic [23:0] quo; // Current quotient register
    logic dividing; // Divider active flag


    // Divider next-state combinational signals
    logic [31:0] r_comb; // Shifted remainder candidate for current cycle
    logic qb_comb; // Quotient bit generated this cycle
    logic [23:0] quo_comb; // Updated quotient with newly generated bit

    // Helper function:
    // Saturates a signed value into signed 32-bit range.
    // Prevents wraparound overflow during fixed-point SMUL.
    function automatic logic signed [31:0] sat32(
        input logic signed [63:0] x
    );
        logic signed [63:0] max_val; 
        logic signed [63:0] min_val; 

        begin
            // Largest positive signed 32-bit value
            max_val = 64'sh000000007fffffff;

            // Most negative signed 32-bit value
            min_val = 64'shffffffff80000000;

            // Positive overflow
            if (x > max_val) begin
                sat32 = max_val[31:0];
            
            // Negative overflow
            end else if (x < min_val) begin
                sat32 = min_val[31:0];
            
            // No overflow
            end else begin
                sat32 = x[31:0];
            end
        end
    endfunction

    // SMUL datapath
    // Computes: out = round_half_up((a * b) / 2^shamt)
    logic signed [63:0] prod; // Full-precision multiply result (32-bit * 32-bit --> 64-bit product)
    logic signed [63:0] rounded; // Rounded/scaled result before saturation/truncation
    always_comb begin
        // Full-precision multiply
        prod = 64'(a) * 64'(b);

        // No scaling shift
        if (shamt == 0) begin
            rounded = prod;
        
        // Scaling shift with round-half-up
        end else begin
            // (prod + (64'sd1 <<< (shamt - 1))) adds the rounding offset
            // >>> shamt is scaling using arithmetic right shift
            rounded = (prod + (64'sd1 <<< (shamt - 1))) >>> shamt;
        end
    end

    // SDIV combinational next-state logic
    // Computes one quotient bit per cycle for: (1 << 23) / a using restoring division
    always_comb begin
        // Default values
        r_comb = '0;
        qb_comb = 1'b0;
        quo_comb = quo;

        // Shift remainder left and feed numerator bit. 
        // Since numerator is fixed (1 << 23), only the first numerator bit is 1 and the rest are 0.
        r_comb = {rem[30:0], (bit_cnt == 5'd23) ? 1'b1 : 1'b0};

        // Determine the next quotient bit
        // if current remainder >= divisor:
        //      quotient bit = 1
        // else:
        //      quotient bit = 0

        // Checks if the divisor fits in the current remainder.
        qb_comb = (r_comb >= $unsigned(a));

        // Store the newly generated quotient bit
        quo_comb[bit_cnt] = qb_comb;
    end

    // Sequential behaviour
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            out <= '0;
            busy <= 1'b0;
            done <= 1'b0;
            dividing <= 1'b0;
            bit_cnt <= '0;
            rem <= '0;
            quo <= '0;
        end else begin
            done <= 1'b0;

            // Start a new operation
            if (start && !busy) begin
                unique case (op)
                    OP_SDIV: begin
                        // Guard against invalid divisor
                        if (a <= 0) begin
                            // Saturate to max positive value
                            out <= 32'sh7fffffff;
                            done <= 1'b1;
                            busy <= 1'b0;
                        end else begin
                            // Start divider
                            busy <= 1'b1;
                            dividing <= 1'b1;

                            // Generate quotient MSB first
                            bit_cnt <= 5'd23;

                            rem <= '0;
                            quo <= '0;
                        end
                    end

                    OP_SMUL: begin
                        out <= sat32(rounded);
                        done <= 1'b1;
                        busy <= 1'b0;
                    end

                    OP_SADD: begin
                        out <= a + b;
                        done <= 1'b1;
                        busy <= 1'b0;
                    end
                    default: begin
                    end
                endcase
            
            // Divider is active
            // Computes the quotient for (1 << 23) / a. 
            // Processes one quotient bit per cycle starting from MSB (bit 23)
            end else if (dividing) begin
                // Update remainder
                // if the divisor fits into the current remainder (qb_comb = 1):
                //      subtract divisor
                // else:
                //      (qb_comb = 0) --> keep remainder unchanged
                rem <= (qb_comb)? (r_comb - $unsigned(a)) : r_comb;

                // Update quotient register
                quo <= quo_comb;

                // Division complete
                if (bit_cnt == 5'd0) begin
                    dividing <= 1'b0;
                    busy <= 1'b0;
                    done <= 1'b1;
                    
                    // Zero-extend 24-bit quotient into 32-bit output
                    out <= {8'b0, quo_comb};

                // Continue generating the next quotient bit
                end else begin
                    bit_cnt <= bit_cnt - 5'd1;
                end
            end
        end
    end

endmodule
