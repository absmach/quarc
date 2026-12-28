// SPDX-License-Identifier: CERN-OHL-P-2.0
// FIPS 197 AES-256 encryption, MSB first. Private, one round per clock.
// Unmasked evaluation implementation. Clear the output after one cycle.
`timescale 1ns/1ps
`default_nettype none
module quarc_aes256 (
    input wire clk, rst_n, start,
    input wire [255:0] key,
    input wire [127:0] block_in,
    output logic done,
    output logic [127:0] block_out
);
    localparam logic [2047:0] S = {
        128'h637c777bf26b6fc53001672bfed7ab76,128'hca82c97dfa5947f0add4a2af9ca472c0,
        128'hb7fd9326363ff7cc34a5e5f171d83115,128'h04c723c31896059a071280e2eb27b275,
        128'h09832c1a1b6e5aa0523bd6b329e32f84,128'h53d100ed20fcb15b6acbbe394a4c58cf,
        128'hd0efaafb434d338545f9027f503c9fa8,128'h51a3408f929d38f5bcb6da2110fff3d2,
        128'hcd0c13ec5f974417c4a77e3d645d1973,128'h60814fdc222a908846eeb814de5e0bdb,
        128'he0323a0a4906245cc2d3ac629195e479,128'he7c8376d8dd54ea96c56f4ea657aae08,
        128'hba78252e1ca6b4c6e8dd741f4bbd8b8a,128'h703eb5664803f60e613557b986c11d9e,
        128'he1f8981169d98e949b1e87e9ce5528df,128'h8ca1890dbfe6426841992d0fb054bb16
    };
    function automatic [7:0] sub(input logic [7:0] x);
        sub = S[2047-x*8 -: 8];
    endfunction
    function automatic [7:0] xt(input logic [7:0] x);
        xt = {x[6:0],1'b0} ^ (8'h1b & {8{x[7]}});
    endfunction
    function automatic [31:0] mix(input logic [31:0] x);
        logic [7:0] a,b,c,d,p;
        begin
            {a,b,c,d} = x;
            p = a^b^c^d;
            mix = {a^p^xt(a^b),b^p^xt(b^c),c^p^xt(c^d),d^p^xt(d^a)};
        end
    endfunction
    logic [3:0] round_no;
    logic [7:0] rc;
    logic [127:0] state, prev, rk;
    wire [127:0] shifted, mixed;
    for (genvar i=0;i<16;i++) begin : g_shift
        localparam integer Src = (i + 4*(i%4))%16;
        assign shifted[127-8*i -: 8] = sub(state[127-8*Src -: 8]);
    end
    for (genvar j=0;j<4;j++) begin : g_mix
        assign mixed[j*32 +: 32] = mix(shifted[j*32 +: 32]);
    end
    wire [31:0] sb = {sub(rk[31:24]),sub(rk[23:16]),sub(rk[15:8]),sub(rk[7:0])};
    wire [31:0] a = prev[127:96] ^ (round_no[0] ? {sb[23:16]^rc,sb[15:0],sb[31:24]} : sb);
    wire [31:0] b = prev[95:64] ^ a;
    wire [31:0] c = prev[63:32] ^ b;
    wire [31:0] d = prev[31:0] ^ c;
    always_ff @(posedge clk) begin
        done <= 0;
        block_out <= 0;
        if (!rst_n || round_no == 14) begin
            if (rst_n) begin
                done <= 1;
                block_out <= shifted ^ rk;
            end
            round_no <= 0;
            state <= 0;
            prev <= 0;
            rk <= 0;
            rc <= 0;
        end else if (round_no != 0) begin
            state <= mixed ^ rk;
            prev <= rk;
            rk <= {a,b,c,d};
            if (round_no[0]) rc <= xt(rc);
            round_no <= round_no + 1'b1;
        end else if (start) begin
            round_no <= 1;
            state <= block_in ^ key[255:128];
            prev <= key[255:128];
            rk <= key[127:0];
            rc <= 1;
        end
    end
endmodule
`default_nettype wire
