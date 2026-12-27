// SPDX-License-Identifier: CERN-OHL-P-2.0
// One logical bank, one request per cycle. OpenRAM samples at the rising
// edge and drives data after the falling edge, before the next rising edge.
`timescale 1ns/1ps
`default_nettype none
module quarc_sky130_bank #(
    parameter integer Depth = 8192,
    localparam integer Width = $clog2(Depth),
    localparam integer Banks = (Depth + 511) / 512
) (
    input wire clk, read_en, write_en,
    input wire [Width-1:0] addr,
    input wire [3:0] be,
    input wire [31:0] wdata,
    output wire [31:0] rdata
);
    wire [Width-10:0] bank = addr[Width-1:9];
    wire [31:0] data [0:Banks-1];
    logic [Width-10:0] bank_q;
    logic read_q;
    wire in_range = {1'b0, addr} < (Width+1)'(Depth);

    always_ff @(posedge clk) begin
        read_q <= in_range && read_en && !write_en;
        bank_q <= bank;
    end
    assign rdata = read_q ? data[bank_q] : 32'b0;

    for (genvar i = 0; i < Banks; i++) begin : g_bank
        wire select_bank = in_range && (read_en || write_en) && bank == i;
        sky130_sram_2kbyte_1rw1r_32x512_8
`ifndef SYNTHESIS
            #(.VERBOSE(0))
`endif
            ram (
                .clk0(clk), .csb0(!select_bank), .web0(!write_en),
                .wmask0(be), .addr0(addr[8:0]), .din0(wdata), .dout0(data[i]),
                .clk1(clk), .csb1(1'b1), .addr1(9'b0), .dout1()
            );
    end
`ifndef SYNTHESIS
    always @(posedge clk) if (read_en || write_en) begin
        assert (in_range && !(read_en && write_en)) else $fatal(1,"invalid SRAM request");
    end
`endif
endmodule
`default_nettype wire
