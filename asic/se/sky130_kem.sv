// SPDX-License-Identifier: CERN-OHL-P-2.0
// Dedicated write and read ports. The consumer samples the response at
// the following rising edge. No output is exposed outside a read cycle.
`timescale 1ns/1ps
`default_nettype none
module quarc_kem_ram #(
    parameter integer Depth = 256,
    localparam integer AddrBits = $clog2(Depth)
) (
    input wire clk, rd, wr,
    input wire [AddrBits-1:0] ra, wa,
    input wire [31:0] wd,
    output wire [31:0] q
);
    logic valid;
    wire [31:0] data;
    always_ff @(posedge clk) valid <= rd;
    assign q = valid ? data : 0;
    if (Depth == 256) begin : small_bank
        sky130_sram_1kbyte_1rw1r_32x256_8
`ifndef SYNTHESIS
            #(.VERBOSE(0))
`endif
            ram (
                .clk0(clk), .csb0(!wr), .web0(1'b0), .wmask0(4'hf),
                .addr0(wa), .din0(wd), .dout0(),
                .clk1(clk), .csb1(!rd), .addr1(ra), .dout1(data)
            );
    end else begin : large_bank
        sky130_sram_2kbyte_1rw1r_32x512_8
`ifndef SYNTHESIS
            #(.VERBOSE(0))
`endif
            ram (
                .clk0(clk), .csb0(!wr), .web0(1'b0), .wmask0(4'hf),
                .addr0(wa), .din0(wd), .dout0(),
                .clk1(clk), .csb1(!rd), .addr1(ra), .dout1(data)
            );
    end
    if (Depth < 256 || Depth > 512) begin : invalid
        $fatal(1,"Unsupported KEM SRAM depth");
    end
`ifndef SYNTHESIS
    always @(posedge clk) begin
        if (rd && ra >= Depth) $fatal(1,"KEM SRAM read out of range");
        if (wr && wa >= Depth) $fatal(1,"KEM SRAM write out of range");
        if (rd && wr && ra == wa) $fatal(1,"KEM SRAM port collision");
    end
`endif
endmodule
`default_nettype wire
