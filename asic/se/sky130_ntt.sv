// SPDX-License-Identifier: CERN-OHL-P-2.0
// SKY130 binding of the NTT primitive. Each bank owns its own macro.
`timescale 1ns/1ps
`default_nettype none
module prim_ram_1r1w #(
    parameter integer Width = 12,
    parameter integer Depth = 256,
    localparam integer AddrW = $clog2(Depth)
) (
    input wire clk_i, re_i,
    input wire [AddrW-1:0] raddr_i,
    output wire [Width-1:0] rdata_o,
    input wire we_i,
    input wire [AddrW-1:0] waddr_i,
    input wire [Width-1:0] wdata_i
);
    if (Depth != 256 || Width != 12) begin : g_wrong_shape
        $fatal(1,"Expected a 256 x 12 NTT bank");
    end

    wire [31:0] data;
    sky130_sram_1kbyte_1rw1r_32x256_8
`ifndef SYNTHESIS
        #(.VERBOSE(0))
`endif
        ram (
            .clk0(clk_i), .csb0(!we_i), .web0(1'b0), .wmask0(4'hf),
            .addr0(waddr_i), .din0({20'b0,wdata_i}), .dout0(),
            .clk1(clk_i), .csb1(!re_i), .addr1(raddr_i), .dout1(data)
        );

    // OpenRAM invalidates its output on idle cycles. Capture the preceding
    // response on the rising edge while still forwarding fresh reads directly.
    logic reading;
    logic [Width-1:0] held;
    always_ff @(posedge clk_i) begin
        reading <= re_i;
        if (reading) held <= data[Width-1:0];
    end
    assign rdata_o = reading ? data[Width-1:0] : held;

`ifndef SYNTHESIS
    always @(posedge clk_i)
        if (re_i && we_i && raddr_i == waddr_i) $fatal(1,"NTT SRAM collision");
`endif
endmodule
`default_nettype wire
