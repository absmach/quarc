// SPDX-License-Identifier: CERN-OHL-P-2.0
// Share one packet engine. The private key service selects distinct TX/RX keys.
// Before cold reset require a fresh TX key or a nonrepeating IV domain.
`timescale 1ns/1ps
`default_nettype none
module quarc_gcm_packets #(
    parameter integer BlockBits = 8
) (
    output wire gcm_clean,
    input wire clk, por_n, rst_n, grant, abort_op, start, decrypt,
    input wire [255:0] key,
    input wire [31:0] tx_domain,
    input wire [95:0] rx_iv,
    output wire [95:0] tx_iv,
    output wire issued, exhausted,
    input wire [15:0] aad_bytes, data_bytes,
    input wire [127:0] expected_tag,
    output wire ready, done, error,
    input wire in_valid, in_aad, in_last,
    input wire [127:0] in_data,
    output wire in_ready,
    input wire out_ready,
    output wire out_valid, out_tag, out_last,
    output wire [4:0] out_bytes,
    output wire [127:0] out_data
);
    logic [63:0] serial;
    wire available;
    assign exhausted = &serial;
    assign ready = available && (decrypt || !exhausted);
    assign issued = start && ready && !decrypt;
    assign tx_iv = issued ? {tx_domain,serial} : 0;
    // Spend on acceptance, including rejected lengths, stalls and aborts.
    always_ff @(posedge clk) begin
        if (!por_n) serial <= 0;
        else if (issued) serial <= serial + 1'b1;
    end
    quarc_gcm #(.BlockBits(BlockBits)) engine (
        .rst_n(por_n && rst_n), .ready(available), .start(start && ready),
        .iv(decrypt ? rx_iv : tx_iv), .*
    );

`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!por_n);
        if (past_valid) begin
            if (issued) assert(!exhausted && !decrypt && tx_iv == {tx_domain,serial});
            if ($past(!por_n)) assert(serial == 0);
            else if ($past(issued)) assert(serial > $past(serial));
            else assert(serial == $past(serial));
            if ($past(por_n && exhausted)) assert(exhausted && !issued);
        end
    end
`endif
endmodule
`default_nettype wire
