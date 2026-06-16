// =====================================================================
// File:        rtl/mmu/adder_tree.sv
// Owner:       j782yang
// Purpose:     combinational log-depth reduction of N products (stage 3 of
//              the MMU pipeline, paper section 5.3)
// Depends on:  npe_pkg.sv
// Integration: inside pe.sv (sums the 16 MAC products)
// Tested by:   testing/unit/test_adder_tree.py (cocotb + verilator)
// Tools:       verilator, cocotb, gtkwave
// =====================================================================
//
// Built as explicit log2(N) stages so the synthesized structure is a balanced
// tree. Output grows clog2(N) bits over the input width — no overflow.

module adder_tree #(
    parameter int N  = 16,
    parameter int IW = 32,
    parameter int OW = IW + $clog2(N)
) (
    input  logic signed [IW-1:0] vin [N],
    output logic signed [OW-1:0] sum
);

    localparam int STAGES = $clog2(N);

    // stage s has N>>s partial sums, each IW+s bits; store all at OW width
    logic signed [OW-1:0] part [STAGES + 1][N];

    always_comb begin
        for (int i = 0; i < N; i++)
            part[0][i] = OW'(vin[i]);
        for (int s = 0; s < STAGES; s++) begin
            for (int i = 0; i < N; i++)
                part[s + 1][i] = '0;
            for (int i = 0; i < (N >> (s + 1)); i++)
                part[s + 1][i] = part[s][2 * i] + part[s][2 * i + 1];
        end
    end

    assign sum = part[STAGES][0];

endmodule
