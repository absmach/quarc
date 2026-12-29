// SPDX-License-Identifier: CERN-OHL-P-2.0
// Cold-recovery integration. Only the four F-RAM pins leave the trusted
// boundary. The OTP macro and factory path are technology-specific.
`timescale 1ns/1ps
`default_nettype none
module quarc_otp_kem (
    input wire clk, por_n, rst_n, access_i, program_i, factory_i,
    input wire [255:0] factory_key_i,
    input wire revoke_i, wipe_i,
    output wire scrubbed_o,
    output wire revoked_o, factory_done_o,
    output wire otp_start_o, otp_program_o,
    output wire [5:0] otp_slot_o,
    output wire [63:0] otp_data_o,
    input wire otp_quiet_i, otp_done_i, otp_error_i,
    input wire [63:0] otp_data_i,
    output wire cs_n, sck, mosi,
    input wire miso,
    input wire grant, abort_op, request, rotate_i,
    input wire [1:0] op,
    input wire [31:0] owner,
    input wire [63:0] expected_epoch,
    output wire ready, usable, done, error, storage_fault, full, occupied,
    output wire [63:0] epoch,
    input wire entropy_valid, entropy_fail,
    input wire [31:0] entropy_word,
    output wire entropy_ready,
    input wire [8:0] pk_addr,
    output wire pk_valid,
    output wire [31:0] pk_data,
    input wire ct_valid,
    output wire ct_ready,
    input wire [31:0] ct_data,
    output wire session_valid,
    output wire [255:0] session0, session1
);
    wire anchor_valid, anchor_error, anchor_ack, bank;
    wire [255:0] root_key;
    wire [31:0] saved_owner, commit_owner;
    wire [63:0] high_water, ticket;
    wire reserve_req, commit_req, commit_bank, commit_occupied;
    wire media_req, media_write, media_bank, media_idle, media_done, media_error;
    wire [8:0] media_index;
    wire [127:0] media_wdata, media_rdata;
    wire enable = por_n && rst_n && access_i;
    wire run = !wipe_i && enable && anchor_valid && !media_error;
    wire core_error, core_done, core_ready;
    // A fresh private reset starts the slot, engine and record sweeps.
    // Keep OTP sensing/programming independent and release reset after
    // one clock so the RAM write ports can run even on a held request.
    logic wiping;
    always_ff @(posedge clk) wiping <= por_n && rst_n && wipe_i;
    wire private_rst_n = por_n && rst_n && (!wipe_i || wiping);
    assign scrubbed_o = private_rst_n && wipe_i && wiping && core_ready && !media_error;
    assign ready = run && core_ready;
    assign done = run && core_done;
    // Keep generation and retirement out of the engine on a read-only
    // platform. An exhausted partition can still restore the last key.
    wire deny = owner == 0 || (rotate_i && op != 1) ||
                ((op == 1 || op == 2) && (full || !program_i));
    logic denied;
    always_ff @(posedge clk) denied <= run && request && ready && deny;
    assign error = run && (core_error || denied);
    assign storage_fault = anchor_error || media_error;

    quarc_key_anchor anchor (
        .clk, .rst_n(por_n && rst_n), .access_i, .program_i, .factory_i, .revoke_i, .revoked_o,
        .factory_key_i, .factory_done_o, .otp_start_o, .otp_program_o,
        .otp_slot_o, .otp_data_o, .otp_quiet_i, .otp_done_i, .otp_error_i, .otp_data_i,
        .anchor_valid, .anchor_error, .anchor_ack, .full, .root_key,
        .occupied, .bank, .saved_owner, .epoch, .high_water, .reserve_req,
        .commit_req, .commit_bank, .commit_occupied, .ticket, .commit_owner
    );
    quarc_key_fram media (
        .clk, .por_n, .req(media_req), .write(media_write), .bank(media_bank),
        .index(media_index), .wdata(media_wdata), .idle(media_idle), .done(media_done),
        .fault(media_error), .rdata(media_rdata), .cs_n, .sck, .mosi, .miso
    );
    quarc_persistent_kem kem (
        // Deny service on a fault but leave the scrub clock and reset
        // released. The enforcer pulses private reset on loss of trust.
        .clk, .rst_n(private_rst_n), .grant(grant && run), .abort_op,
        .request(request && run && !deny), .op, .rotate_i(rotate_i && program_i),
        .owner, .expected_epoch, .ready(core_ready), .usable, .done(core_done), .error(core_error),
        .entropy_valid, .entropy_fail, .entropy_word, .entropy_ready,
        .pk_addr, .pk_valid, .pk_data, .ct_valid, .ct_ready, .ct_data,
        .session_valid, .session0, .session1,
        .root_valid(anchor_valid), .anchor_valid, .occupied, .bank, .root_key,
        .saved_owner, .epoch, .high_water, .reserve_req, .commit_req, .commit_bank,
        .commit_occupied, .ticket, .commit_owner, .anchor_ack, .anchor_error,
        .media_req, .media_write, .media_bank, .media_index, .media_wdata,
        .media_idle, .media_done, .media_error, .media_rdata
    );
endmodule
`default_nettype wire
