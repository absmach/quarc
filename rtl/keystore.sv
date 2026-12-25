// One private bank. Only the enforcer generates addresses. Reset scrubbing
// uses the normal write port so this can infer synchronous block RAM.
`default_nettype none
`timescale 1ns/1ps
module keystore #(
    parameter integer Depth = 4352
) (
    input  logic clk,
    input  logic read_en,
    input  logic write_en,
    input  logic [$clog2(Depth)-1:0] addr,
    input  logic [31:0] wdata,
    output logic [31:0] rdata
);
    logic [31:0] mem [0:Depth-1];
    always_ff @(posedge clk) begin
        if (write_en) mem[addr] <= wdata;
        if (read_en) rdata <= mem[addr];
        else rdata <= 0;
    end
endmodule
`default_nettype wire
