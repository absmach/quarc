// mlkem_masked_top.sv - both masked ML-KEM blocks for leak_mlkem.cpp
`default_nettype none
module mlkem_masked_top (
    input  wire clk, rst_n, cv, rv,
    input  wire [3:0]  b0, b1,
    input  wire [11:0] w0, w1, lo, width,
    input  wire [31:0] rnd_c,
    input  wire [8:0]  rnd_r,
    output wire co, ro, in0, in1,
    output wire [11:0] c0, c1
);
    cbd_masked u_cbd (.clk(clk), .rst_n(rst_n), .in_valid(cv), .in_ready(), .bits0(b0),
        .bits1(b1), .rnd(rnd_c), .out_valid(co), .coef0(c0), .coef1(c1));
    range_masked u_rng (.clk(clk), .rst_n(rst_n), .in_valid(rv), .in_ready(), .w0(w0), .w1(w1),
        .lo(lo), .width(width), .rnd(rnd_r), .out_valid(ro), .in0(in0), .in1(in1));
endmodule
`default_nettype wire
