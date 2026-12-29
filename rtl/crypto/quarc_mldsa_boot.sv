// SPDX-License-Identifier: CERN-OHL-P-2.0
// Optional one-attempt QMB1 signed boot profile. See docs/mldsa-boot.md.
`timescale 1ns/1ps
`default_nettype none
module quarc_mldsa_boot #(
    parameter integer AddrBits = 12,
    parameter bit VerifyRecovery = 0,
    parameter logic [31:0] Target = 1,
    parameter logic [2:0] PrimarySources = 3'b111, BackupSources = 3'b111
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire storage_valid_i, storage_error_i, program_ack_i,
    input wire [67:0] bank0_i, bank1_i,
    input wire [1:0] selector_i,
    output wire [1:0] bank_we_o, selector_data_o,
    output wire selector_we_o,
    output wire [67:0] bank_data_o,
    output wire sense_req_o,
    input wire sense_valid_i, sense_error_i, sealed_i,
    input wire [255:0] primary_i, backup_i,
    input wire [1:0] revoked_i,
    input wire pmp_locked_i, wipe_done_i,
    output wire wipe_req_o, debug_enable_o, rom_enable_o, app_enable_o,
    output wire trial_o, healthy_o, confirmed_o,
    input wire load_i, load_grant_i, valid_i, last_i,
    input wire [31:0] words_i, data_i,
    input wire [1:0] source_i,
    output wire data_ready_o, locked_o,
    input wire fetch_i,
    input wire [31:0] offset_i,
    output wire fetch_valid_o, denied_o,
    output wire [31:0] fetch_data_o,
    input wire start_i,
    input wire [31:0] attempt_i, version_i,
    output wire start_ready_o, auth_ready_o,
    input wire auth_valid_i, auth_last_i,
    input wire [7:0] auth_byte_i,
    input wire health_valid_i, health_ok_i, commit_i, recovery_ok_i,
    input wire [31:0] health_attempt_i, commit_attempt_i, recovery_version_i,
    input wire [255:0] recovery_signer_i,
    // VerifyRecovery: select the second window at load, then hold the
    // platform's persistent recovery protection through confirmation.
    input wire recovery_load_i, recovery_protected_i,
    output wire recovery_locked_o, recovery_auth_o, recovery_verified_o,
    output wire [1:0] lifecycle_o,
    output wire [31:0] floor_o,
    output wire [3:0] failure_o,
    output wire fault_o
);
    typedef enum logic [3:0] {WaitImage, Read, Capture, Pad, Launch, Compress,
        BeginVerify, Auth, Manifest, WaitVerdict, Issued, Failed, NextImage} phase_t;
    phase_t phase;
    wire live = cold_ni && rst_ni && !abort_i;
    wire trust, anchor_fault, allowed, recovery_allowed;
    wire [255:0] signer;
    quarc_rot_anchors anchors (
        .recovery_signer_i(VerifyRecovery ? signer : recovery_signer_i),
        .signer_i(signer), .trust_valid_o(trust), .fault_o(anchor_fault),
        .key_allowed_o(allowed), .recovery_key_allowed_o(recovery_allowed), .*
    );

    wire image_fault, read_error, returned, rom, app, policy_ready, verifying;
    wire [1:0] source;
    wire [31:0] length, result, rescue_length, rescue_result;
    wire [1:0] rescue_source;
    wire candidate_ready, rescue_ready, rescue_returned, rescue_fault;
    wire protected_pair = !VerifyRecovery || (recovery_locked_o && recovery_protected_i);
    logic measuring_rescue, checking_rescue;
    logic [255:0] rescue_digest;
    logic [31:0] rescue_version;
    wire [31:0] measured_length = measuring_rescue ? rescue_length : length;
    wire [31:0] measured_word = measuring_rescue ? rescue_result : result;
    wire measured_valid = measuring_rescue ? rescue_returned : returned;
    logic [31:0] index, attempt, version;
    wire local_fault = anchor_fault || image_fault || rescue_fault || phase == Failed ||
                       (phase != WaitImage && !protected_pair);
    assign fault_o = live && (local_fault || failure_o != 0);
    assign rom_enable_o = rom && !fault_o;
    assign app_enable_o = app && !fault_o && phase == Issued;
    wire internal_read = phase == Read && rom_enable_o;
    wire fetch = fetch_i && app_enable_o;
    wire rescue_load = VerifyRecovery && recovery_load_i;
    assign data_ready_o = candidate_ready || rescue_ready;
    if (VerifyRecovery) begin : gen_rescue
        quarc_rot_image #(.AddrBits(AddrBits)) recovery (
            .clk_i, .cold_ni, .rst_ni, .abort_i,
            .start_i(load_i && rescue_load), .load_grant_i,
            .words_i, .source_i, .valid_i, .last_i, .data_i, .ready_o(rescue_ready),
            .locked_o(recovery_locked_o), .fault_o(rescue_fault), .words_o(rescue_length),
            .source_o(rescue_source), .rom_enable_i(rom_enable_o), .app_enable_i(1'b0),
            .read_i(internal_read && measuring_rescue), .fetch_i(1'b0), .offset_i(index),
            .valid_o(rescue_returned), .error_o(), .data_o(rescue_result)
        );
    end else begin : gen_external
        assign {rescue_ready,recovery_locked_o,rescue_fault,rescue_returned} = 0;
        assign {rescue_length,rescue_source,rescue_result} = 0;
    end
    quarc_rot_image #(.AddrBits(AddrBits)) image (
        .clk_i, .cold_ni, .rst_ni, .abort_i, .start_i(load_i && !rescue_load), .load_grant_i,
        .words_i, .source_i, .valid_i, .last_i, .data_i, .ready_o(candidate_ready),
        .locked_o, .fault_o(image_fault), .words_o(length), .source_o(source),
        .rom_enable_i(rom_enable_o), .app_enable_i(app_enable_o),
        .read_i((internal_read && !measuring_rescue) || fetch), .fetch_i(fetch),
        .offset_i(internal_read ? index : offset_i), .valid_o(returned),
        .error_o(read_error), .data_o(result)
    );
    assign fetch_valid_o = app_enable_o && returned;
    assign fetch_data_o = fetch_valid_o ? result : 0;
    assign denied_o = live && fetch_i && (!app_enable_o || read_error);

    // Hash only the immutable RAM readback. Byte zero is data_i[7:0].
    logic [511:0] block_bits;
    logic [3:0] position;
    logic first, padded, final_block;
    wire hash_done;
    wire [255:0] digest;
    wire [63:0] bit_length = {27'b0,measured_length,5'b0};
    wire [31:0] swapped = {measured_word[7:0],measured_word[15:8],measured_word[23:16],measured_word[31:24]};
    wire [31:0] pad_word = !padded ? 32'h80000000 :
                           position == 14 ? bit_length[63:32] :
                           position == 15 && final_block ? bit_length[31:0] : 0;
    quarc_sha256_block measure (
        .clk(clk_i), .rst_n(live), .start(phase == Launch), .first,
        .load(1'b0), .block_in(block_bits), .done(hash_done), .digest
    );

    logic [415:0] header;
    logic [12:0] count;
    wire verifier_ready, verifier_done, verified, verifier_idle;
    wire accept_start = start_i && start_ready_o;
    assign start_ready_o = phase == WaitImage && protected_pair && policy_ready && verifier_idle && !fault_o;
    wire begin_verify = phase == BeginVerify && policy_ready && !fault_o;
    assign auth_ready_o = phase == Auth && verifying && verifier_ready && !fault_o;
    wire feeding = phase == Manifest;
    wire bound, binding_fault, binding_ready;
    wire [31:0] bound_version;
    wire next_verify = phase == NextImage && bound && verifying && verifier_idle && !fault_o;
    assign recovery_auth_o = auth_ready_o && checking_rescue;
    assign recovery_verified_o = VerifyRecovery && bound && live && !fault_o;

    quarc_mldsa_verify verifier (
        .clk(clk_i), .rst_n(live), .abort_i(fault_o), .start(begin_verify || next_verify),
        .message_bytes(32'd52), .context_bytes(8'd0),
        .valid(verifying && (feeding || (phase == Auth && auth_valid_i))),
        .last(feeding && count == 51), .octet(feeding ? header[415:408] : auth_byte_i),
        .ready(verifier_ready), .idle(verifier_idle), .done(verifier_done),
        .verified, .signer_o(signer)
    );
    wire [1:0] role_source = checking_rescue ? rescue_source : source;
    wire role_ok = (signer == primary_i && PrimarySources[role_source]) ||
                   (signer == backup_i && BackupSources[role_source]);
    wire verdict = phase == WaitVerdict && verifying && verifier_done;
    if (VerifyRecovery) begin : gen_binding
        quarc_rot_recovery evidence (
            .clk_i, .cold_ni, .rst_ni, .abort_i, .start_i(begin_verify),
            .locked_i(protected_pair), .attempt_i(attempt), .candidate_source_i(source),
            .recovery_source_i(rescue_source), .recovery_image_i(rescue_digest),
            .verdict_valid_i(verdict && checking_rescue), .signature_ok_i(verified),
            .key_allowed_i(recovery_allowed && role_ok), .verdict_attempt_i(attempt),
            .version_i(rescue_version), .verdict_source_i(rescue_source),
            .verdict_image_i(rescue_digest), .ready_o(binding_ready),
            .recovery_ok_o(bound), .recovery_version_o(bound_version), .fault_o(binding_fault)
        );
    end else begin : gen_supervisor
        assign binding_ready = 0;
        assign binding_fault = 0;
        assign bound = recovery_ok_i && recovery_allowed;
        assign bound_version = recovery_version_i;
    end
    quarc_rot_v1 policy (
        .trust_valid_i(trust && !local_fault), .ram_locked_i(locked_o),
        .rom_enable_o(rom), .app_enable_o(app), .start_ready_o(policy_ready),
        .verify_ready_o(verifying), .start_i(begin_verify), .attempt_i(attempt),
        .source_i(source), .image_i(digest), .verdict_valid_i(verdict && !checking_rescue),
        .signature_ok_i(verified), .key_allowed_i(allowed && role_ok && (!VerifyRecovery || bound)),
        .verdict_attempt_i(attempt), .verdict_source_i(source), .verdict_image_i(digest),
        .version_i(version), .recovery_ok_i(bound), .recovery_version_i(bound_version), .*
    );

    always_ff @(posedge clk_i) begin
        if (!live) phase <= WaitImage;
        else if (fault_o || binding_fault || (start_i && !start_ready_o) ||
                 (load_i && (rescue_ready || candidate_ready)) ||
                 (phase != WaitImage && phase != Issued &&
                  (!pmp_locked_i || !locked_o || !rom_enable_o))) phase <= Failed;
        else case (phase)
            WaitImage: if (accept_start) begin
                measuring_rescue <= VerifyRecovery;
                checking_rescue <= VerifyRecovery;
                rescue_version <= recovery_version_i;
                attempt <= attempt_i;
                version <= version_i;
                index <= 0;
                position <= 0;
                first <= 1;
                padded <= 0;
                final_block <= 0;
                phase <= Read;
            end
            Read: phase <= Capture;
            Capture: if (!measured_valid) phase <= Failed;
            else begin
                block_bits <= {block_bits[479:0],swapped};
                position <= position+1'b1;
                index <= index+1'b1;
                if (&position) phase <= Launch;
                else if (index+1 == measured_length) phase <= Pad;
                else phase <= Read;
            end
            Pad: begin
                block_bits <= {block_bits[479:0],pad_word};
                padded <= 1;
                if (position == 14 && padded) final_block <= 1;
                position <= position+1'b1;
                if (&position) phase <= Launch;
            end
            Launch: phase <= Compress;
            Compress: if (hash_done) begin
                first <= 0;
                if (final_block && measuring_rescue) begin
                    rescue_digest <= digest;
                    measuring_rescue <= 0;
                    index <= 0;
                    position <= 0;
                    first <= 1;
                    padded <= 0;
                    final_block <= 0;
                    phase <= Read;
                end else if (final_block) phase <= BeginVerify;
                else if (index == measured_length) phase <= Pad;
                else phase <= Read;
            end
            BeginVerify, NextImage: if (begin_verify || next_verify) begin
                if (checking_rescue)
                    header <= {"QMB1",Target,30'b0,rescue_source,rescue_version,rescue_length,rescue_digest};
                else header <= {"QMB1",Target,30'b0,source,version,length,digest};
                count <= 0;
                phase <= Auth;
            end
            Auth: if (auth_ready_o && auth_valid_i) begin
                if (auth_last_i != (count == 5260)) phase <= Failed;
                else if (auth_last_i) begin count <= 0; phase <= Manifest; end
                else count <= count+1'b1;
            end
            Manifest: if (verifier_ready) begin
                header <= {header[407:0],8'b0};
                count <= count+1'b1;
                if (count == 51) phase <= WaitVerdict;
            end
            WaitVerdict: if (verdict) begin
                if (checking_rescue) begin
                    checking_rescue <= 0;
                    if (binding_ready) phase <= NextImage;
                    else phase <= Failed;
                end else phase <= Issued;
            end
            Issued: ;
            default: phase <= Failed;
        endcase
    end
endmodule
`default_nettype wire
