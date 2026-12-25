// noise_source.sv - eight ring oscillators for the ECP5 FPGA
//
// The raw noise is the timing jitter of free-running loops of 3 to 10 LUTs.
// Each ring has its own flip-flop, so the XOR never sees a fast signal, and the
// lengths differ so that rings are less likely to lock to each other.
//
// This is a technology file: a chip replaces it with its own noise source.
// Simulation uses $random. How much entropy the rings give depends on the
// device and placement and must be measured on hardware.

`default_nettype none
`timescale 1ns/1ps

module noise_source (
    input  wire  clk,
    input  wire  en,
    output logic noise      // registered, may still be metastable
);
`ifdef QUARC_SIM
    always_ff @(posedge clk) noise <= en ? $random : 1'b0;
`else
    localparam int RINGS = 8;
    logic [RINGS-1:0] tap;

    for (genvar r = 0; r < RINGS; r++) begin : g_ring
        localparam int LEN = r + 3;
        (* keep *) wire [LEN-1:0] n;
        // One NAND closes the loop and stops it at 1 when disabled
        (* keep *) LUT4 #(.INIT(16'h7777)) u_nand (
            .A(n[LEN-1]), .B(en), .C(1'b0), .D(1'b0), .Z(n[0]));
        for (genvar i = 1; i < LEN; i++) begin : g_buf
            (* keep *) LUT4 #(.INIT(16'hAAAA)) u_buf (
                .A(n[i-1]), .B(1'b0), .C(1'b0), .D(1'b0), .Z(n[i]));
        end
        always_ff @(posedge clk) tap[r] <= n[LEN-1];
    end

    always_ff @(posedge clk) noise <= ^tap;
`endif
endmodule

`default_nettype wire
