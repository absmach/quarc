// SPDX-License-Identifier: CERN-OHL-P-2.0
// Volatile evaluation service. Only public exchange bytes reach the peer.
// Keep policy, entropy, provisioning and the application on trusted paths.
`timescale 1ns/1ps
`default_nettype none
module quarc_channel_service #(
    parameter integer BlockBits = 8, TimeoutBits = 26, PacketTimeoutBits = TimeoutBits
) (
    output wire kem_clean, exchange_clean, slot_clean, gcm_clean,
    input wire clk, por_n, rst_n, grant, close_session, begin_exchange,
    input wire [255:0] pinned_signer, device_id, peer,
    output wire available, failed, connected,
    input wire wipe_i, policy_valid_i, policy_fault_i, lifecycle_fault_i,
    input wire [1:0] policy_state_i, lifecycle_i,
    input wire boot_confirmed_i, transition_i, generate_grant_i, sign_grant_i,
    input wire [31:0] owner_i,
    input wire generate_i,
    output wire generate_ready, key_valid, fault, wiped,
    input wire [10:0] public_addr,
    output wire [7:0] public_byte,
`ifdef QUARC_CHANNEL_SHARED
    output wire [255:0] public_id,
`endif
    // These are three distinct entropy streams. Never duplicate a sample.
    input wire raw_valid, raw_fail, sign_raw_valid, sign_raw_fail, entropy_valid, entropy_fail,
    input wire [31:0] raw_word, sign_raw_word, entropy_word,
    output wire raw_ready, sign_raw_ready, entropy_ready,
    // Peer exchange.
    output wire pk_valid, ct_ready, challenge_valid, proof_ready,
    output wire [31:0] pk_word,
    input wire pk_ready, ct_valid, proof_valid,
    input wire [31:0] ct_word,
    input wire [7:0] proof_byte,
    output wire [63:0] challenge_id,
    output wire [255:0] public_key,
    output wire response_valid, response_last, finish_valid, confirm_ready,
    output wire [7:0] response_byte,
    output wire [95:0] finish_iv,
    output wire [127:0] finish_tag,
    input wire response_ready, finish_ready, confirm_valid,
    input wire [127:0] confirm_tag,
    // Application port.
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
`ifdef QUARC_CHANNEL_SHARED
    wire proof_use, verify_start, verify_valid, verify_last;
    wire [7:0] verify_byte;
    wire parked_key, proof_idle, verify_ready, proof_done, proof_ok;
    wire [255:0] proof_id;
`endif
    wire kem_enable, kem_pk_ready, kem_ct_valid, kem_pk_valid, kem_ct_ready, kem_result, kem_fault;
    wire [31:0] kem_pk_word, kem_ct_word;
    wire [255:0] share0, share1;
    wire sign_ready, message_ready, signature_valid, signature_last;
    wire [7:0] signature_byte, message_byte;
    wire sign_i, sign_cancel, message_valid, message_last, signature_ready;
    wire [31:0] message_bytes;
    wire alarm = raw_fail || sign_raw_fail || entropy_fail;
    logic cancel_q;
    // Register the cancel path to avoid feeding the signer's enable back
    // through its wipe input. A partial response must never resume.
    always_ff @(posedge clk) begin
        if (!por_n || !rst_n) cancel_q <= 0;
        else cancel_q <= sign_cancel;
    end
    quarc_channel_kem service (.*);
    quarc_managed_sign #(.SharedXof(1)) signer (
`ifdef QUARC_CHANNEL_SHARED
        .proof_ready(verify_ready),
`endif
        .rst_n(por_n && rst_n), .wipe_i(wipe_i || cancel_q), .grant_i(grant),
        .raw_word(sign_raw_word), .raw_valid(sign_raw_valid), .raw_ready(sign_raw_ready),
        .raw_fail(alarm), .*
    );
    quarc_channel #(.BlockBits(BlockBits), .TimeoutBits(TimeoutBits),
                    .PacketTimeoutBits(PacketTimeoutBits)) core (
        .grant(grant && sign_grant_i && !wipe_i && !cancel_q), .raw_fail(alarm), .*
    );
endmodule
`default_nettype wire
