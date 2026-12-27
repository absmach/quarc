// SPDX-License-Identifier: CERN-OHL-P-2.0
// OpenRAM 2 KiB. Port 0 is shared because loading and reads never overlap.
`timescale 1ns/1ps
`default_nettype none
module quarc_rot_staging_macro #(
    parameter integer AddrBits = 9
) (
    input wire clk_i, write_i, read_i,
    input wire [AddrBits-1:0] addr_i,
    input wire [31:0] data_i,
    output wire [31:0] data_o
);
    if (AddrBits != 9) begin : g_wrong_capacity
        $fatal(1,"SKY130 staging requires 512 words");
    end
    sky130_sram_2kbyte_1rw1r_32x512_8 u_sram (
        .clk0(clk_i), .csb0(!(read_i || write_i)), .web0(!write_i),
        .wmask0(4'hf), .addr0(addr_i), .din0(data_i), .dout0(data_o),
        .clk1(clk_i), .csb1(1'b1), .addr1(9'd0), .dout1()
    );
endmodule
`default_nettype wire
