// SPDX-License-Identifier: CERN-OHL-P-2.0
// SPI endpoint for QuarcH02 negotiation and one authenticated read-only command.
`timescale 1ns/1ps
`default_nettype none
module quarc_se_status (
    input wire clk, rst_n, eligible, status_grant, connected,
    input wire cs_n, sck, mosi,
    output wire miso, miso_oe,
    // Supervisor owns both credentials and grants. Only peer bytes use SPI.
    input wire negotiation_grant, available, failed,
    output wire close_session, begin_exchange,
    output wire [255:0] peer,
    input wire pk_valid, ct_ready, challenge_valid, proof_ready,
    input wire [31:0] pk_word,
    output wire pk_ready, ct_valid, proof_valid,
    output wire [31:0] ct_word,
    output wire [7:0] proof_byte,
    input wire [63:0] challenge_id,
    input wire [255:0] public_key,
    input wire response_valid, response_last, finish_valid, confirm_ready,
    input wire [7:0] response_byte,
    input wire [95:0] finish_iv,
    input wire [127:0] finish_tag,
    output wire response_ready, finish_ready, confirm_valid,
    output wire [127:0] confirm_tag,
    // Exclusive application port of quarc_channel_service.
    input wire [63:0] handle,
    output wire [63:0] requested_handle,
    output wire start, decrypt, abort_op,
    output wire [95:0] rx_iv,
    input wire [95:0] tx_iv,
    input wire issued, exhausted,
    output wire [15:0] aad_bytes, data_bytes,
    output wire [127:0] expected_tag,
    input wire ready, done, error,
    output wire in_valid, in_aad, in_last,
    output wire [127:0] in_data,
    input wire in_ready,
    output wire out_ready,
    input wire out_valid, out_tag, out_last,
    input wire [4:0] out_bytes,
    input wire [127:0] out_data
);
    // Bind even a queued SPI reply to the original live channel.
    logic [63:0] bound_handle;
    assign close_session = !rst_n || !eligible || !negotiation_grant;
    wire permitted = !close_session && !failed;
    wire bound = |bound_handle;
    wire live = permitted && bound && connected && status_grant && handle == bound_handle;
    wire enabled = bound ? live : permitted;

    wire rx_valid, rx_last, tx_ready;
    wire [7:0] rx_kind, rx_data;
    wire [12:0] rx_length;
    typedef enum logic [4:0] {Load, Begin, Public, Word, Challenge, Signature,
                              Finish, Confirm, WaitPeer, Ack, Open, Cipher, Verify,
                              Checked, Seal, Plain, Body, Tag, Complete, Send, Deny} phase_t;
    phase_t phase;
    logic [255:0] packet;
    logic [10:0] pos;
    logic [7:0] expected;
    logic match, final_word;
    wire ordered = rx_kind == expected;
    wire proving = phase == Load && ordered && expected == 8'h13;
    wire rx_ready = phase == Load && (!proving || proof_ready);
    wire tx_valid = phase == Public ? pk_valid :
                    phase == Challenge ? challenge_valid :
                    phase == Signature ? response_valid :
                    phase == Finish ? finish_valid :
                    phase == Send || phase == Ack;
    wire tx_last = (phase == Public && pos == 1183) ||
                   (phase == Challenge && pos == 39) ||
                   (phase == Finish && pos == 27) ||
                   (phase == Send && pos == 31) || phase == Ack;
    wire [4:0] key_pos = pos[4:0] - 5'd8;
    wire [223:0] finish = {finish_iv,finish_tag};
    wire [7:0] tx_data = phase == Public ? pk_word[pos[1:0]*8+:8] :
                         phase == Challenge ? (pos < 8 ? challenge_id[63-pos[2:0]*8-:8] :
                                               public_key[key_pos*8+:8]) :
                         phase == Signature ? response_byte :
                         phase == Finish ? finish[223-pos[4:0]*8-:8] :
                         phase == Send ? packet[255:248] : 0;
    quarc_se_spi spi (.enable(enabled), .reject(phase == Deny), .*);

    assign begin_exchange = enabled && phase == Begin && available;
    // Use one shift direction for all frames and wire little-endian lanes.
    for (genvar i=0; i<32; i++) begin : g_peer
        assign peer[8*i+:8] = packet[255-8*i-:8];
    end
    assign pk_ready = enabled && phase == Public && tx_ready && &pos[1:0];
    assign ct_valid = enabled && phase == Word;
    assign ct_word = peer[255:224];
    assign proof_valid = enabled && proving && rx_valid;
    assign proof_byte = rx_data;
    assign response_ready = enabled && phase == Signature && tx_ready;
    assign finish_ready = enabled && phase == Finish && tx_ready && tx_last;
    assign confirm_valid = enabled && phase == Confirm;
    assign confirm_tag = packet[127:0];

    assign requested_handle = live ? bound_handle : 0;
    assign start = live && (phase == Open || (phase == Seal && !exhausted));
    assign decrypt = phase == Open;
    assign abort_op = !live || phase == Deny;
    assign rx_iv = packet[255:160];
    assign expected_tag = packet[127:0];
    assign aad_bytes = 0;
    assign data_bytes = 4;
    assign in_valid = live && (phase == Cipher || phase == Plain);
    assign in_aad = 0;
    assign in_last = 1;
    // v1 status response, Locked, confirmed.
    assign in_data = {phase == Cipher ? packet[159:128] : 32'h01810201,96'b0};
    assign out_ready = live && (phase == Verify || phase == Body || phase == Tag);

    always_ff @(posedge clk) begin
        if (!permitted || (bound && (!connected || bound_handle != handle))) begin
            bound_handle <= 0;
            expected <= 8'h11;
        end else if (phase == WaitPeer && connected && |handle) begin
            bound_handle <= handle;
            expected <= 8'h15;
        end else if (enabled && tx_ready && tx_valid && tx_last && !bound)
            expected <= expected + 1'b1;

        if (!enabled || phase == Deny) begin
            phase <= Load;
            packet <= 0;
            pos <= 0;
            match <= 0;
            final_word <= 0;
        end else if (live && error) phase <= Deny;
        else case (phase)
            // SPI enforces lengths before publication. Drain wrong-order frames
            // without advancing the channel or consuming any proof bytes.
            Load: if (rx_valid && rx_ready) begin
                if (!ordered) begin
                    if (rx_last) phase <= Deny;
                end else case (expected)
                    8'h11, 8'h12: begin
                        packet <= {packet[247:0],rx_data};
                        if (expected == 8'h11) begin
                            if (rx_last) phase <= available ? Begin : Deny;
                        end else begin
                            pos <= pos + 1'b1;
                            if (&pos[1:0]) begin
                                phase <= Word;
                                final_word <= rx_last;
                            end
                        end
                    end
                    8'h13: if (rx_last) phase <= Signature;
                    8'h14, 8'h15: begin
                        packet <= {packet[247:0],rx_data};
                        if (rx_last) phase <= expected == 8'h14 ? Confirm :
                                              live && rx_length == 32 ? Open : Deny;
                    end
                    default: phase <= Deny;
                endcase
            end
            Begin: if (available) phase <= Public;
            Word: if (ct_ready) begin
                pos <= 0;
                phase <= final_word ? Challenge : Load;
            end
            Public, Challenge, Finish, Ack: if (tx_ready && tx_valid) begin
                pos <= tx_last ? 0 : pos + 1'b1;
                if (tx_last) phase <= Load;
            end
            Signature: if (response_valid && response_ready && response_last) phase <= Finish;
            Confirm: if (confirm_ready) phase <= WaitPeer;
            WaitPeer: if (connected && |handle) phase <= Ack;
            Open: if (ready) phase <= Cipher;
            Cipher: if (in_ready) phase <= Verify;
            Verify: if (out_valid) begin
                match <= !out_tag && out_last && out_bytes == 4 &&
                         out_data == {32'h01010000,96'b0};
                phase <= Checked;
            end
            Checked: phase <= done && match ? Seal : Deny;
            Seal: if (exhausted) phase <= Deny;
                  else if (ready) begin
                      packet <= {tx_iv,160'b0};
                      phase <= issued ? Plain : Deny;
                  end
            Plain: if (in_ready) phase <= Body;
            Body: if (out_valid) begin
                packet[159:128] <= out_data[127:96];
                phase <= !out_tag && !out_last && out_bytes == 4 ? Tag : Deny;
            end
            Tag: if (out_valid) begin
                packet[127:0] <= out_data;
                phase <= out_tag && out_last && out_bytes == 16 ? Complete : Deny;
            end
            Complete: phase <= done ? Send : Deny;
            Send: if (tx_ready) begin
                packet <= {packet[247:0],8'b0};
                pos <= tx_last ? 0 : pos + 1'b1;
                if (tx_last) phase <= Load;
            end
            default: phase <= Deny;
        endcase
    end
endmodule
`default_nettype wire
