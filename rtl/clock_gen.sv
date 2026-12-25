// ULX3S uses its 25 MHz oscillator directly. The top-level power-on
// reset still holds Ibex and the bus in reset during startup.
`default_nettype none
`timescale 1ns/1ps

module clock_gen (
    input  wire  clk_in,
    output logic clk,
    output logic locked      // asynchronous; clk is stable while high
);

    assign clk = clk_in;
    assign locked = 1'b1;
endmodule
`default_nettype wire
