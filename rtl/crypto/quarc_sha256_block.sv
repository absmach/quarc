// SPDX-License-Identifier: CERN-OHL-P-2.0
// FIPS 180-4, one SHA-256 compression block, most significant byte first.
// The caller owns padding. All state is private to the random subsystem.
`default_nettype none
`timescale 1ns/1ps
module quarc_sha256_block #(
    parameter bit WordLoad = 0
) (
    input wire clk, rst_n, start, first, load,
    input wire [511:0] block_in,
    output logic done,
    output logic [255:0] digest
);
    localparam logic [255:0] IV =
        256'h6a09e667bb67ae853c6ef372a54ff53a510e527f9b05688c1f83d9ab5be0cd19;
    localparam logic [2047:0] K = {
        128'h428a2f9871374491b5c0fbcfe9b5dba5,128'h3956c25b59f111f1923f82a4ab1c5ed5,
        128'hd807aa9812835b01243185be550c7dc3,128'h72be5d7480deb1fe9bdc06a7c19bf174,
        128'he49b69c1efbe47860fc19dc6240ca1cc,128'h2de92c6f4a7484aa5cb0a9dc76f988da,
        128'h983e5152a831c66db00327c8bf597fc7,128'hc6e00bf3d5a7914706ca635114292967,
        128'h27b70a852e1b21384d2c6dfc53380d13,128'h650a7354766a0abb81c2c92e92722c85,
        128'ha2bfe8a1a81a664bc24b8b70c76c51a3,128'hd192e819d6990624f40e3585106aa070,
        128'h19a4c1161e376c082748774c34b0bcb5,128'h391c0cb34ed8aa4a5b9cca4f682e6ff3,
        128'h748f82ee78a5636f84c878148cc70208,128'h90befffaa4506cebbef9a3f7c67178f2
    };
    function automatic [31:0] rot(input [31:0] x, input integer n);
        rot = (x >> n) | (x << (32-n));
    endfunction
    logic [31:0] a,b,c,d,e,f,g,h;
    logic [31:0] w[0:15];
    logic [5:0] round_idx;
    logic busy;
    wire [31:0] s0 = rot(w[1],7) ^ rot(w[1],18) ^ (w[1] >> 3);
    wire [31:0] s1 = rot(w[14],17) ^ rot(w[14],19) ^ (w[14] >> 10);
    wire [31:0] sum0 = rot(a,2) ^ rot(a,13) ^ rot(a,22);
    wire [31:0] sum1 = rot(e,6) ^ rot(e,11) ^ rot(e,25);
    wire [31:0] t1 = h + sum1 + ((e & f) ^ (~e & g)) +
                     K[2047-32*round_idx -: 32] + w[0];
    wire [31:0] t2 = sum0 + ((a & b) ^ (a & c) ^ (b & c));
    wire [255:0] updated = {t1+t2,a,b,c,d+t1,e,f,g};
    // Use the same clear path at reset and on the final round. The
    // schedule doubles as the sample buffer in the streaming profile.
    always_ff @(posedge clk) begin
        if (!rst_n || (busy && &round_idx)) begin
            for (int i=0;i<16;i++) w[i] <= 0;
        end else if (!WordLoad && start && !busy) begin
            for (int i=0;i<16;i++) w[i] <= block_in[511-32*i -: 32];
        end else if (busy || (WordLoad && load && !start)) begin
            for (int i=0;i<15;i++) w[i] <= w[i+1];
            w[15] <= busy ? w[0] + s0 + w[9] + s1 : block_in[31:0];
        end
    end

    always_ff @(posedge clk) begin
        done <= 0;
        if (!rst_n) begin
            busy <= 0;
            round_idx <= 0;
            digest <= 0;
            {a,b,c,d,e,f,g,h} <= 0;
        end else if (!busy && start) begin
            busy <= 1;
            round_idx <= 0;
            if (first) digest <= IV;
            {a,b,c,d,e,f,g,h} <= first ? IV : digest;
        end else if (busy) begin
            round_idx <= round_idx + 1'b1;
            {a,b,c,d,e,f,g,h} <= updated;
            if (&round_idx) begin
                busy <= 0;
                done <= 1;
                for (int i=0;i<8;i++)
                    digest[32*i+:32] <= digest[32*i+:32] + updated[32*i+:32];
                {a,b,c,d,e,f,g,h} <= 0;
            end
        end
    end
endmodule
`default_nettype wire
