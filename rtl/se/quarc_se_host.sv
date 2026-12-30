// SPDX-License-Identifier: CERN-OHL-P-2.0
// Opt-in SE composition. Only UART, LEDs and SPI are external I/O.
// All supervisor and entropy ports are internal, synchronous to clk.
`timescale 1ns/1ps
`default_nettype none
module quarc_se_host #(
    parameter bit HasStorage = 0
) (
    input wire clk_25mhz, uart_rx, cs_n, sck, mosi,
    output wire uart_tx, miso, miso_oe,
    output wire [2:0] led,
    output wire clk, eligible, platform_fault,
    output wire cleanup_done, fatal, escalated,
    input wire storage_ack, storage_fault,
    input wire record_valid_i,
    input wire [31:0] record_owner_i,
    input wire [255:0] record_device_i, record_signer_i,
    output wire storage_req, storage_retire,
    input wire authorized, generate_grant_i, generate_i, enroll_i,
    input wire negotiation_i, status_grant,
    input wire [31:0] owner_i,
    input wire [255:0] device_i, signer_i,
    input wire [10:0] public_addr,
    output wire [7:0] public_byte,
    output wire generate_ready, key_valid, enroll_ready, enrolled, connected, fault, wiped,
    input wire raw_valid, raw_fail, sign_raw_valid, sign_raw_fail, entropy_valid, entropy_fail,
    input wire [31:0] raw_word, sign_raw_word, entropy_word,
    output wire raw_ready, sign_raw_ready, entropy_ready
);
    wire por_n, se_hold, se_ram_clean, se_ram_fault, retire_allowed;
    wire [1:0] policy_state_i, lifecycle_i;
    quarc_top soc (
        .clk_25mhz, .uart_rx, .uart_tx, .led,
        .spi_sck(1'b0), .spi_mosi(1'b0), .spi_cs_n(1'b1), .spi_miso(),
        .se_cleanup_done(cleanup_done), .se_hold, .se_ram_clean, .se_ram_fault,
        .se_clk_o(clk), .se_por_no(por_n), .se_retire_allowed_o(retire_allowed),
        .se_policy_o(policy_state_i), .se_lifecycle_o(lifecycle_i),
        .se_eligible_o(eligible), .se_fault_o(platform_fault)
    );

    wire [255:0] device_id, pinned_signer, peer, public_id;
    quarc_se_enrollment #(.HasStorage(HasStorage)) enrollment (.*);
    wire grant, kem_clean, exchange_clean, slot_clean, gcm_clean;
    quarc_se_alert #(.HasStorage(HasStorage)) alerts (
        .retire_allowed, .storage_ack, .storage_fault, .storage_req, .storage_retire,
        .clk, .por_n, .authorized, .eligible, .owner_valid(|owner_i),
        .rma(lifecycle_i == 2'd3), .hold(se_hold), .ram_clean(se_ram_clean),
        .platform_fault(platform_fault || se_ram_fault), .entropy_fault(raw_fail || sign_raw_fail || entropy_fail),
        .signer_fault(fault), .clean({wiped,kem_clean,exchange_clean,slot_clean,gcm_clean}),
        .grant, .cleanup_done, .fatal, .escalated
    );
    wire negotiation_grant = enrolled && negotiation_i;
    // Break the signer fault feedback path. The endpoint still closes immediately.
    logic enrolled_q;
    always_ff @(posedge clk) enrolled_q <= enrolled;
    wire available, failed, close_session, begin_exchange;
    wire pk_valid, ct_ready, challenge_valid, proof_ready;
    wire pk_ready, ct_valid, proof_valid, response_valid, response_last;
    wire finish_valid, confirm_ready, response_ready, finish_ready, confirm_valid;
    wire [31:0] pk_word, ct_word;
    wire [7:0] proof_byte, response_byte;
    wire [63:0] challenge_id, handle, requested_handle;
    wire [255:0] public_key;
    wire [95:0] finish_iv, rx_iv, tx_iv;
    wire [127:0] finish_tag, confirm_tag, expected_tag, in_data, out_data;
    wire start, decrypt, abort_op, issued, exhausted, ready, done, error;
    wire [15:0] aad_bytes, data_bytes;
    wire in_valid, in_aad, in_last, in_ready, out_ready, out_valid, out_tag, out_last;
    wire [4:0] out_bytes;

    // Keep clocking through revocation. Eligibility already includes boot
    // confirmation, policy recovery, lifecycle, transition and alert checks.
    quarc_channel_service #(.BlockBits(2)) channel (
        .rst_n(por_n), .wipe_i(!grant), .policy_valid_i(eligible),
        .policy_fault_i(platform_fault), .lifecycle_fault_i(platform_fault),
        .boot_confirmed_i(eligible), .transition_i(!eligible),
        .sign_grant_i(enrolled_q && negotiation_i), .*
    );
    quarc_se_status endpoint (.rst_n(por_n), .*);
endmodule
`default_nettype wire
