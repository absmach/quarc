// SPDX-License-Identifier: CERN-OHL-P-2.0
// ML-DSA-65 public verification workspace. Banks 0..4 hold z, 5 holds
// c, 6 holds the current t1 row and 7 accumulates the reconstructed row.
`timescale 1ns/1ps
`default_nettype none
module quarc_mldsa_poly (
    input wire clk, rst_n, start,
    input wire [1:0] op, // forward, inverse, -t*c, accumulate A*z
    input wire [10:0] addr,
    input wire we,
    input wire [22:0] data,
    output logic [22:0] result,
    output logic done
);
    localparam logic [23:0] Q = 8380417;
    function automatic [22:0] addq(input [22:0] a,b);
        logic [23:0] s;
        s = {1'b0,a}+{1'b0,b};
        if (s >= Q) s = s-Q;
        addq = s[22:0];
    endfunction
    function automatic [22:0] subq(input [22:0] a,b);
        logic [23:0] s;
        s = {1'b0,a}-{1'b0,b};
        if (s[23]) s = s+Q;
        subq = s[22:0];
    endfunction
    function automatic [22:0] half(input [22:0] a);
        logic [23:0] s;
        s = {1'b0,a}+(a[0] ? Q : 0);
        half = s[23:1];
    endfunction
    typedef enum logic [3:0] {Idle, ReadA, ReadB, Multiply, Fold1, Fold2,
        Fold3, Reduce, WriteA, WriteB} state_t;
    state_t state;
    logic [22:0] mem [0:2047], roots [0:255];
    initial $readmemh("rtl/crypto/mldsa_zetas.mem",roots);
    logic [22:0] a, factor, zeta, reduced;
    logic [45:0] product;
    logic [35:0] r1;
    logic [26:0] r2;
    logic [23:0] r3;
    logic [1:0] mode;
    logic [2:0] bank;
    logic [7:0] j, span, twiddle;
    wire [7:0] k = j + span;
    wire inverse = mode == 1;
    wire [10:0] left = {bank,j};
    wire [10:0] right = mode == 2 ? {3'd5,j} : mode == 3 ? {3'd7,j} : {bank,k};
    wire [10:0] ra = state == ReadA ? left : state == ReadB ? right : addr;
    wire [10:0] wa = state == WriteA ? left : state == WriteB ?
                     (mode[1] ? {3'd7,j} : right) : addr;
    wire [22:0] first = inverse ? half(addq(a,result)) : addq(a,reduced);
    logic [22:0] second;
    always_comb case (mode)
        0: second = subq(a,reduced);
        1: second = half(reduced);
        2: second = subq(0,reduced);
        default: second = addq(result,reduced);
    endcase
    // Keep the second read stable through both write cycles.
    always_ff @(posedge clk) begin
        if (state == ReadA || state == ReadB || state == Idle) result <= mem[ra];
        zeta <= roots[twiddle];
        if (state == WriteA || state == WriteB || (state == Idle && we))
            mem[wa] <= state == WriteA ? first : state == WriteB ? second : data;
    end
    wire [22:0] lhs = mode == 2 ? a : mode == 3 ? factor : zeta;
    wire [22:0] rhs = mode == 2 ? result : mode == 3 ? a :
                      inverse ? subq(result,a) : result;
    wire [23:0] canonical = r3 >= Q ? r3-Q : r3;
    always_ff @(posedge clk) begin
        done <= 0;
        if (!rst_n) begin
            state <= Idle;
            a <= 0; factor <= 0; product <= 0; reduced <= 0;
            r1 <= 0; r2 <= 0; r3 <= 0;
        end
        else case (state)
            Idle: if (start) begin
                mode <= op;
                bank <= addr[10:8];
                j <= op[1] ? addr[7:0] : 0;
                span <= op == 1 ? 1 : 128;
                twiddle <= op == 1 ? 255 : 1;
                factor <= data;
                state <= ReadA;
            end
            ReadA: state <= ReadB;
            ReadB: begin a <= result; state <= Multiply; end
            Multiply: begin product <= lhs * rhs; state <= Fold1; end
            // 2^23 = 8191 (mod q). Three folds leave a residue below 2q.
            Fold1: begin
                r1 <= {13'b0,product[22:0]} + {product[45:23],13'b0} - {13'b0,product[45:23]};
                state <= Fold2;
            end
            Fold2: begin
                r2 <= {4'b0,r1[22:0]} + {1'b0,r1[35:23],13'b0} - {14'b0,r1[35:23]};
                state <= Fold3;
            end
            Fold3: begin
                r3 <= {1'b0,r2[22:0]} + {7'b0,r2[26:23],13'b0} - {20'b0,r2[26:23]};
                state <= Reduce;
            end
            Reduce: begin
                reduced <= canonical[22:0];
                if (mode[1]) state <= WriteB;
                else state <= WriteA;
            end
            WriteA: state <= WriteB;
            WriteB: begin
                state <= ReadA;
                if (mode[1] || (k == 255 && span == (inverse ? 128 : 1))) begin
                    done <= 1;
                    state <= Idle;
                end else if (((j+8'd1) & span) != 0) begin
                    twiddle <= inverse ? twiddle-1'b1 : twiddle+1'b1;
                    j <= k+1'b1;
                    if (k == 255) span <= inverse ? span << 1 : span >> 1;
                end else j <= j+1'b1;
            end
            default: state <= Idle;
        endcase
    end
endmodule
`default_nettype wire
