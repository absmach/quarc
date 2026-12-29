// SPDX-License-Identifier: CERN-OHL-P-2.0
// Four bits of a GHASH multiplication, most significant bit first.
`timescale 1ns/1ps
`default_nettype none
module quarc_ghash_step (
    input wire [3:0] bits_i,
    input wire [127:0] v_i, z_i,
    output logic [127:0] v_o, z_o
);
    always_comb begin
        v_o = v_i;
        z_o = z_i;
        for (integer j=3;j>=0;j--) begin
            z_o = z_o ^ (v_o & {128{bits_i[j]}});
            v_o = (v_o >> 1) ^ (128'he1000000000000000000000000000000 & {128{v_o[0]}});
        end
    end
endmodule
`default_nettype wire
