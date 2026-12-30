// SPDX-License-Identifier: CERN-OHL-P-2.0
// Post-confirmation SPI endpoint for a single read-only command.
`timescale 1ns/1ps
`default_nettype none
module quarc_se_status (
    input wire clk, rst_n, eligible, status_grant, connected,
    input wire cs_n, sck, mosi,
    output wire miso, miso_oe,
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
    wire permitted = rst_n && eligible && connected && status_grant && |handle;
    wire live = permitted && bound_handle == handle;
    always_ff @(posedge clk) bound_handle <= permitted ? handle : 0;

    wire rx_valid, rx_last, tx_ready;
    wire [7:0] rx_kind, rx_data;
    wire [12:0] rx_length;
    typedef enum logic [3:0] {Load, Open, Cipher, Verify, Checked, Seal,
                              Plain, Body, Tag, Complete, Send, Deny} phase_t;
    phase_t phase;
    logic [255:0] packet;
    logic [4:0] pos;
    logic match;
    quarc_se_spi spi (
        .enable(live), .rx_ready(phase == Load),
        .tx_valid(phase == Send), .tx_last(&pos), .tx_data(packet[255:248]),
        .reject(phase == Deny), .*
    );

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
        if (!live || phase == Deny) begin
            phase <= Load;
            packet <= 0;
            pos <= 0;
            match <= 0;
        end else if (error) phase <= Deny;
        else case (phase)
            Load: if (rx_valid) begin
                packet <= {packet[247:0],rx_data};
                if (rx_last)
                    phase <= rx_kind == 8'h15 && rx_length == 32 ? Open : Deny;
            end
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
                pos <= pos + 1'b1;
                if (&pos) phase <= Load;
            end
            default: phase <= Deny;
        endcase
    end
endmodule
`default_nettype wire
