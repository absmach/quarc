// The private datapath keeps arithmetic shares on separate NTT cores.
// This wrapper is converted with ntt_pkg and ntt_core for Verilog tools.
`timescale 1ns/1ps
module kem_ntt import ntt_pkg::*; (
    input wire clk, rst_n, start,
    input wire [2:0] op,
    output wire done,
    input wire req, we,
    input wire [8:0] addr,
    input wire [23:0] din,
    output wire [23:0] dout
);
    wire [1:0] finished;
    for (genvar i=0; i<2; i++) begin : g_domain
        ntt_core core (
            .clk_i(clk), .rst_ni(rst_n), .start_i(start), .op_i(ntt_op_e'(op)),
            .busy_o(), .done_o(finished[i]), .host_req_i(req), .host_we_i(we),
            .host_addr_i(addr), .host_wdata_i(din[i*12+:12]),
            .host_rdata_o(dout[i*12+:12])
        );
    end
    assign done = &finished;
endmodule
