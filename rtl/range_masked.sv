// range_masked.sv - is a masked coefficient inside a public range?
//
// For w = w0 + w1 mod q the Boolean-shared result (in0 ^ in1) is 1 when
// (w - lo) mod q < width. lo and width are public. ML-KEM decapsulation needs
// nothing else to decode the message (one range) and to compare a masked
// ciphertext with a public one (the range that compresses to its value).
//
// With s = ((w0 - lo) mod q) + w1 the answer is the XOR of the signs of
// s - width, s - q and s - (q + width). Three bit-serial masked adders work in
// parallel on carry' = c ^ ((x ^ c) & (y ^ c)); constants stay in share 0. Two
// register stages per bit keep the share domains apart, glitches included:
//   u, v   x ^ c and y ^ c, with x and y freshly shared
//   p      partial products of a domain-oriented AND, cross terms with fresh r
// 29 cycles per coefficient. rnd must be fresh in every cycle.

`default_nettype none
`timescale 1ns/1ps

module range_masked (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         in_valid,
    output logic        in_ready,
    input  wire  [11:0] w0,
    input  wire  [11:0] w1,
    input  wire  [11:0] lo,
    input  wire  [11:0] width,
    input  wire  [8:0]  rnd,
    output logic        out_valid,      // one cycle
    output logic        in0,
    output logic        in1
);
    localparam logic [13:0] Q = 14'd3329;

    logic        load, run, mult;
    logic [3:0]  cnt;
    logic [11:0] xq, wq, y;
    logic [12:0] diff;
    logic [13:0] x [3];
    logic [2:0]  x_lsb, u0, u1, v0, v1, p00, p01, p10, p11, c0, c1, c0_next, c1_next;

    assign in_ready = !load && !run;
    assign diff     = {1'b0, w0} - {1'b0, lo};
    assign x_lsb    = {x[2][0], x[1][0], x[0][0]};
    assign c0_next  = c0 ^ p00 ^ p01;
    assign c1_next  = c1 ^ p10 ^ p11;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            {load, run, mult, out_valid, in0, in1} <= '0;
            cnt <= '0;
            {xq, wq, y} <= '0;
            for (int j = 0; j < 3; j++) x[j] <= '0;
            {u0, u1, v0, v1, p00, p01, p10, p11, c0, c1} <= '0;
        end else begin
            load      <= 1'b0;
            out_valid <= 1'b0;
            if (in_valid && in_ready) begin
                xq   <= diff[12] ? 12'(diff + Q[12:0]) : diff[11:0];
                y    <= w1;
                wq   <= width;
                load <= 1'b1;
            end
            if (load) begin
                x[0] <= {2'b0, xq} - {2'b0, wq};
                x[1] <= {2'b0, xq} - Q;
                x[2] <= {2'b0, xq} - Q - {2'b0, wq};
                {p00, p01, p10, p11, c0, c1} <= '0;
                cnt  <= '0;
                mult <= 1'b0;
                run  <= 1'b1;
            end
            if (run && !mult) begin
                c0 <= c0_next;
                c1 <= c1_next;
                if (cnt == 4'd13) begin             // sign bits
                    in0       <= ^x_lsb ^ ^c0_next;
                    in1       <= ^c1_next;
                    out_valid <= 1'b1;
                    run       <= 1'b0;
                end else begin
                    u0   <= x_lsb ^ rnd[2:0] ^ c0_next;
                    u1   <= rnd[2:0] ^ c1_next;
                    v0   <= rnd[5:3] ^ c0_next;
                    v1   <= {3{y[0]}} ^ rnd[5:3] ^ c1_next;
                    mult <= 1'b1;
                end
            end
            if (run && mult) begin
                p00  <= u0 & v0;
                p01  <= (u0 & v1) ^ rnd[8:6];
                p10  <= (u1 & v0) ^ rnd[8:6];
                p11  <= u1 & v1;
                for (int j = 0; j < 3; j++) x[j] <= {1'b0, x[j][13:1]};
                y    <= {1'b0, y[11:1]};
                cnt  <= cnt + 4'd1;
                mult <= 1'b0;
            end
        end
    end
endmodule

`default_nettype wire
