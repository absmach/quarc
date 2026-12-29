// SPDX-License-Identifier: CERN-OHL-P-2.0
// Bind the private OTP profile to a managed lifecycle and its durable
// policy store. All policy, isolation and grant inputs are trusted.
`timescale 1ns/1ps
`default_nettype none
module quarc_managed_kem (
    input wire clk, por_n, rst_n, access_i, program_i, factory_i,
    input wire [255:0] factory_key_i,
    input wire policy_valid_i, policy_fault_i, lifecycle_fault_i,
    input wire [1:0] policy_state_i, lifecycle_i,
    input wire isolated_i, boot_confirmed_i, transition_i,
    input wire wipe_req_i,
    output wire policy_error_o, wipe_done_o,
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
    localparam logic [1:0] Mfg = 0, Prov = 1, Locked = 2, Rma = 3;
    logic [1:0] highest;
    logic halted;
    wire live = por_n && rst_n;
    wire rollback = policy_valid_i && policy_state_i < highest;
    wire fault = lifecycle_fault_i || policy_fault_i || rollback;
    // Preserve the published floor across client reset and access loss.
    // The persistent policy store supplies the floor after a cold reset.
    always_ff @(posedge clk) begin
        if (!por_n) begin
            highest <= Mfg;
            halted <= 0;
        end else if (rst_n) begin
            if (fault) halted <= 1;
            if (policy_valid_i && !fault && policy_state_i > highest)
                highest <= policy_state_i;
        end
    end
    assign policy_error_o = live && (fault || halted);
    // Neither a transient RMA decode nor the invalid-store sentinel
    // authorizes a burn. Wait for a stable, published state.
    wire agreed = live && access_i && !policy_error_o && !transition_i &&
                  policy_valid_i && policy_state_i == lifecycle_i &&
                  policy_state_i == highest;
    wire factory = !wipe_req_i && agreed && lifecycle_i == Mfg && factory_i && isolated_i && program_i;
    wire revoke = agreed && lifecycle_i == Rma && !factory_i && isolated_i && program_i;
    wire service = !wipe_req_i && agreed && (lifecycle_i == Prov || lifecycle_i == Locked) &&
                   !factory_i && boot_confirmed_i;
    wire enable = factory || revoke || service;
    wire write_enable = factory || revoke || (service && lifecycle_i == Prov && program_i);

    // Fault wipes never authorize programming. Only a published RMA
    // with verified revocation can finish the lifecycle handshake.
    wire scrubbed;
    wire wipe = wipe_req_i || policy_error_o;
    assign wipe_done_o = wipe_req_i && revoke && revoked_o && scrubbed && !storage_fault;
    quarc_otp_kem core (
        .wipe_i(wipe), .scrubbed_o(scrubbed),
        .access_i(enable), .program_i(write_enable), .factory_i(factory),
        .factory_key_i(factory ? factory_key_i : 256'b0), .revoke_i(revoke),
        .grant(service && grant), .request(service && request), .*
    );
endmodule
`default_nettype wire
