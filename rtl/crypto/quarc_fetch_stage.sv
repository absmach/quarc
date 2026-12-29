// SPDX-License-Identifier: CERN-OHL-P-2.0
// One request register for the fixed-latency quarc_bus instruction port.
// The bus accepts every request and responds one cycle later, in order.
// This stage is unsuitable for a bus with backpressure or variable latency.
`timescale 1ns/1ps
`default_nettype none
module quarc_fetch_stage (
    input wire clk, live,
    input wire req,
    input wire [31:0] addr,
    output wire gnt, valid, err,
    output wire [31:0] data,
    output wire rom_req,
    output logic [31:0] rom_addr,
    input wire rom_valid, rom_err,
    input wire [31:0] rom_data
);
    logic pending, issued;
    assign gnt = live && req;
    assign rom_req = live && pending;
    always_ff @(posedge clk) begin
        pending <= gnt;
        // Keep the late request decision off the address register enables.
        rom_addr <= live ? addr : 0;
        issued <= rom_req;
    end
    // Cancel both stages on loss of authority. Never replay a response
    // from a previous boot, even if the ROM itself stays out of reset.
    assign valid = live && issued && rom_valid;
    assign err = valid && rom_err;
    assign data = valid ? rom_data : 32'h0000_0013;
endmodule
`default_nettype wire
