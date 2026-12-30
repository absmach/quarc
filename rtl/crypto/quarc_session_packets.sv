// SPDX-License-Identifier: CERN-OHL-P-2.0
// One private slot and one packet engine. Require fresh keys on every open.
`timescale 1ns/1ps
`default_nettype none
module quarc_session_packets #(
    parameter integer BlockBits = 8
) (
`ifdef QUARC_CHANNEL_SHARED
    output wire sha_active, sha_start, sha_first,
    output wire [511:0] sha_block,
    input wire sha_done,
    input wire [255:0] sha_digest,
`endif
    output wire slot_clean, gcm_clean,
    input wire clk, por_n, rst_n, grant, close_session,
    input wire open_session, authenticated, kem_valid, x_valid,
    input wire [255:0] session0, session1, shared, transcript,
    output wire open_ready, active, handles_exhausted, open_error,
    output wire [63:0] handle,
    input wire [63:0] requested_handle,
    input wire start, decrypt, abort_op,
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
    wire key_valid;
    wire [255:0] packet_key;
    wire request = start && ready;
    quarc_session slot (
        .start(open_session), .ready(open_ready), .error(open_error),
        .exhausted(handles_exhausted), .*
    );

    // Directional keys allow a fixed zero domain. Reserve all ones.
    // Accept gaps so a sender may spend a serial on a cancelled packet.
    logic [63:0] rx_floor, pending_floor;
    logic pending, rejected;
    wire fresh = rx_iv[95:64] == 0 && !(&rx_iv[63:0]) && rx_iv[63:0] >= rx_floor;
    wire launch = key_valid && (!decrypt || fresh);
    wire completed, failed;
    quarc_gcm_packets #(.BlockBits(BlockBits)) packets (
        .start(launch), .grant(active), .key(packet_key), .tx_domain(32'b0),
        .done(completed), .error(failed), .*
    );
    assign done = active && completed;
    assign error = active && (failed || rejected);

    // GCM exposes verified plaintext only. Spend on first presentation,
    // even under backpressure, so a partial read followed by abort cannot
    // be replayed. A verified empty message completes without an output.
    wire commit_rx = pending && (out_valid || completed);
    always_ff @(posedge clk) begin
        if (!active) begin
            rx_floor <= 0;
            pending_floor <= 0;
            pending <= 0;
            rejected <= 0;
        end else begin
            rejected <= request && !launch;
            if (commit_rx) rx_floor <= pending_floor;
            if (launch) begin
                pending <= decrypt;
                pending_floor <= rx_iv[63:0] + 1'b1;
            end else if (failed || commit_rx) pending <= 0;
        end
    end

`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!por_n);
        else begin
            if (launch) assert(request && active && requested_handle == handle);
            if (launch && decrypt) assert(rx_iv[95:64] == 0 &&
                rx_iv[63:0] >= rx_floor && !(&rx_iv[63:0]));
            if (pending) assert(pending_floor > rx_floor);
            if (issued) assert(launch && !decrypt);
            if (!active) assert(!out_valid && !in_ready && !issued && !key_valid);
            if (!$past(active)) assert(rx_floor == 0 && !pending);
            else if ($past(commit_rx)) begin
                assert(rx_floor == $past(pending_floor) && rx_floor > $past(rx_floor));
                assert(!pending);
            end else assert(rx_floor == $past(rx_floor));
            if ($past(launch && decrypt)) begin
                assert(pending && pending_floor == $past(rx_iv[63:0]) + 1'b1);
            end
        end
    end
`endif
endmodule
`default_nettype wire
