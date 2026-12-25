// SPDX-License-Identifier: Apache-2.0
// Characterization harness. Expose all private interfaces, including
// independent maintenance policy inputs from the trusted supervisor.
`default_nettype none
`timescale 1ns/1ps
module rot_extended (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire storage_valid_i, storage_error_i, program_ack_i,
    input wire [67:0] bank0_i, bank1_i,
    input wire [1:0] selector_i,
    output wire [1:0] bank_we_o, selector_data_o,
    output wire selector_we_o,
    output wire [67:0] bank_data_o,
    input wire pmp_locked_i, ram_locked_i, wipe_done_i,
    output wire wipe_req_o, debug_enable_o, rom_enable_o, app_enable_o,
    output wire start_ready_o, verify_ready_o, trial_o, healthy_o, confirmed_o,
    input wire start_i,
    input wire [31:0] attempt_i,
    input wire [1:0] source_i,
    input wire [255:0] image_i,
    input wire verdict_valid_i, signature_ok_i, key_allowed_i,
    input wire [31:0] verdict_attempt_i, version_i,
    input wire [1:0] verdict_source_i,
    input wire [255:0] verdict_image_i,
    input wire health_valid_i, health_ok_i,
    input wire [31:0] health_attempt_i,
    input wire commit_i, recovery_ok_i,
    input wire [31:0] commit_attempt_i, recovery_version_i,
    output wire [1:0] lifecycle_o,
    output wire [31:0] floor_o,
    output wire [3:0] failure_o,
    input wire [2:0] request_i,
    input wire isolated_i, factory_grant_i, prerequisites_ok_i, retire_grant_i, maintenance_start_i,
    input wire [255:0] new_primary_i, new_backup_i,
    input wire [1:0] retire_i,
    input wire policy_valid_i,
    input wire [1:0] lifecycle_i,
    input wire [31:0] floor_i,
    input wire release_ok_i, maintenance_recovery_ok_i,
    input wire [255:0] signer_i, recovery_signer_i,
    input wire [31:0] release_version_i, maintenance_recovery_version_i,
    output wire sense_req_o,
    input wire sense_valid_i, sense_error_i, sealed_i,
    input wire [255:0] primary_i, backup_i,
    input wire [1:0] revoked_i,
    input wire anchor_ack_i,
    output wire [4:0] program_o,
    output wire [255:0] data_o,
    output wire ready_o, done_o, fault_o
);
    wire trust, signer_allowed, recovery_allowed;
    quarc_rot_storage anchors (
        .start_i(maintenance_start_i), .program_ack_i(anchor_ack_i),
        .recovery_ok_i(maintenance_recovery_ok_i),
        .recovery_version_i(maintenance_recovery_version_i),
        .trust_valid_o(trust), .key_allowed_o(signer_allowed),
        .recovery_key_allowed_o(recovery_allowed), .*
    );
    quarc_rot_v1 policy (
        .trust_valid_i(trust), .key_allowed_i(signer_allowed && key_allowed_i),
        .recovery_ok_i(recovery_allowed && recovery_ok_i), .*
    );
endmodule
`default_nettype wire
