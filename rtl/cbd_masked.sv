// cbd_masked.sv - masked ML-KEM noise sampler (centred binomial, eta = 2)
//
// Takes four pseudorandom bits in two Boolean shares and returns
// (bit 0 + bit 1) - (bit 2 + bit 3) mod q in two arithmetic shares.
// Each bit x = x0 ^ x1 is converted with a fresh r, uniform mod q:
//   u = x0 - r        registered, so nothing after it sees x0 and r
//   share 0 = x1 ? 1 - u : u          share 1 = x1 ? -r : r
// No combinational path meets both shares of a bit, so glitches cannot join
// them. Five cycles per coefficient. rnd must be fresh in every cycle.

`default_nettype none
`timescale 1ns/1ps

module cbd_masked (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         in_valid,
    output logic        in_ready,
    input  wire  [3:0]  bits0,
    input  wire  [3:0]  bits1,
    input  wire  [31:0] rnd,
    output logic        out_valid,      // one cycle
    output logic [11:0] coef0,
    output logic [11:0] coef1
);
    localparam logic [12:0] Q = 13'd3329;

    function automatic [11:0] add_q(input [11:0] a, input [11:0] b);
        logic [12:0] s;
        s = {1'b0, a} + {1'b0, b};
        if (s >= Q) s = s - Q;
        add_q = s[11:0];
    endfunction

    function automatic [11:0] sub_q(input [11:0] a, input [11:0] b);
        logic [12:0] s;
        s = {1'b0, a} - {1'b0, b};
        if (s[12]) s = s + Q;
        sub_q = s[11:0];
    endfunction

    // floor(rnd * q / 2^32): uniform up to 2^-20. q = 2^11 + 2^10 + 2^8 + 1
    logic [43:0] scaled;
    assign scaled = {1'b0, rnd, 11'b0} + {2'b0, rnd, 10'b0} + {4'b0, rnd, 8'b0} + {12'b0, rnd};

    logic [3:0]  b0, b1;
    logic [2:0]  cnt;                   // bits left to convert
    logic        busy2, neg, first, last, x1_q;
    logic [11:0] u, r, a0, a1;

    assign in_ready = (cnt == 3'd0) && !busy2;
    assign a0 = x1_q ? sub_q(12'd1, u) : u;
    assign a1 = x1_q ? sub_q(12'd0, r) : r;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt       <= '0;
            busy2     <= 1'b0;
            out_valid <= 1'b0;
            {b0, b1, neg, first, last, x1_q} <= '0;
            {u, r, coef0, coef1} <= '0;
        end else begin
            out_valid <= 1'b0;
            busy2     <= 1'b0;
            if (in_valid && in_ready) begin
                b0  <= bits0;
                b1  <= bits1;
                cnt <= 3'd4;
            end
            if (cnt != 3'd0) begin
                u     <= sub_q({11'b0, b0[0]}, scaled[43:32]);
                r     <= scaled[43:32];
                x1_q  <= b1[0];
                neg   <= (cnt <= 3'd2);
                first <= (cnt == 3'd4);
                last  <= (cnt == 3'd1);
                b0    <= {1'b0, b0[3:1]};
                b1    <= {1'b0, b1[3:1]};
                cnt   <= cnt - 3'd1;
                busy2 <= 1'b1;
            end
            if (busy2) begin
                coef0 <= neg ? sub_q(coef0, a0) : add_q(first ? 12'd0 : coef0, a0);
                coef1 <= neg ? sub_q(coef1, a1) : add_q(first ? 12'd0 : coef1, a1);
                out_valid <= last;
            end
        end
    end
endmodule

`default_nettype wire
