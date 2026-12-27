// SPDX-License-Identifier: CERN-OHL-P-2.0
// CPU-independent managed boot, locked staging and private SPI NOR.
`timescale 1ns/1ps
`default_nettype none
module quarc_rot_boot #(
    parameter integer AddrBits = 6,
    parameter logic [23:0] Base = 24'h100000
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    // Protected policy port and factory controls.
    input wire factory_i, factory_grant_i, eligible_i, isolated_i, init_start_i,
    input wire [31:0] init_floor_i,
    output wire init_ready_o, init_done_o, fault_o,
    output wire req_o, write_o,
    output wire [2:0] addr_o,
    output wire [31:0] wdata_o,
    input wire idle_i, done_i, error_i,
    input wire [31:0] rdata_i,
    // Trusted supervisor. Hold recovery selection and grant through the session.
    input wire recovery_i, grant_i, load_i, install_i, publish_i,
    input wire [31:0] words_i, data_i,
    input wire valid_i, last_i,
    output wire load_ready_o, data_ready_o, staged_o, published_o, preferred_o,
    output wire [1:0] source_o,
    output wire [31:0] length_o,
    output wire cs_no, sck_o, mosi_o,
    input wire miso_i,
    // Private image port. The host must authenticate the requesting master.
    input wire read_i, fetch_i,
    input wire [31:0] offset_i,
    output wire valid_o, denied_o,
    output wire [31:0] data_o,
    input wire trust_valid_i, pmp_locked_i, wipe_done_i,
    output wire wipe_req_o, debug_enable_o, rom_enable_o, app_enable_o,
    output wire start_ready_o, verify_ready_o, trial_o, healthy_o, confirmed_o,
    input wire start_i,
    input wire [31:0] attempt_i,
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
    output wire [3:0] failure_o
);
    wire live = cold_ni && rst_ni && !abort_i;
    logic selected, rescue, started, halted;
    wire policy_fault, slot_fault, image_fault, locked, staged, published;
    wire rom, app, ready, verifying, trial, healthy, confirmed;
    wire slot_ready, take, load, push, last, accept;
    wire [31:0] size, word_in, result;
    wire [1:0] slot;
    wire flash_req, flash_write, flash_idle, flash_done, flash_fault;
    wire [31:0] address, payload, response;
    wire valid, denied;
    wire mismatch = selected && recovery_i != rescue;
    wire runtime = live && !factory_i && !halted && !policy_fault && failure_o == 0;
    wire permit = runtime && selected && !mismatch && grant_i && trust_valid_i;
    wire flash_abort = !permit || rescue;
    wire available = permit && rom && !started && (rescue || slot_ready);
    wire bad_control = mismatch || (load_i && (!available || (rescue && install_i))) ||
                       (rescue && publish_i) || (started && !permit);
    wire bad = policy_fault || failure_o != 0 || slot_fault || image_fault || bad_control;
    wire enabled = permit && !bad;
    // The slot sequencer leaves Staged during publication. The confirmed
    // image remains locked and authorized through readback and completion.
    wire staged_ok = locked && (rescue || staged || confirmed);
    assign fault_o = live && (halted || bad);
    assign load_ready_o = available && !(rescue && install_i);
    assign data_ready_o = enabled && (rescue ? accept : take);
    assign staged_o = enabled && staged_ok;
    assign published_o = enabled && !rescue && published;
    assign rom_enable_o = enabled && rom;
    assign app_enable_o = enabled && app && staged_ok;
    assign start_ready_o = enabled && ready && staged_ok;
    assign verify_ready_o = enabled && verifying && staged_ok;
    assign trial_o = app_enable_o && trial;
    assign healthy_o = app_enable_o && healthy;
    assign confirmed_o = app_enable_o && confirmed;
    assign valid_o = enabled && valid;
    assign data_o = valid_o ? result : 0;
    assign denied_o = live && (denied || (read_i && !enabled));

    always_ff @(posedge clk_i) begin
        if (!live) begin
            selected <= 0;
            rescue <= 0;
            started <= 0;
            halted <= 0;
        end else begin
            if (!selected && !factory_i) begin
                selected <= 1;
                rescue <= recovery_i;
            end
            if (load_i && available) started <= 1;
            if (bad) halted <= 1;
        end
    end

    quarc_rot_managed u_managed (
        .abort_i(abort_i || halted), .fault_o(policy_fault),
        .ram_locked_i(locked && permit), .source_i(source_o),
        .rom_enable_o(rom), .app_enable_o(app), .start_ready_o(ready),
        .verify_ready_o(verifying), .trial_o(trial), .healthy_o(healthy),
        .confirmed_o(confirmed), .start_i(start_i && staged_ok && enabled),
        .commit_i(commit_i && enabled && !rescue), .*
    );
    quarc_rot_nor_storage #(.AddrBits(AddrBits), .Base(Base)) u_nor (
        .abort_i(flash_abort), .grant_i(permit), .repair_i(1'b0),
        .req_i(flash_req), .write_i(flash_write), .addr_i(address), .wdata_i(payload),
        .idle_o(flash_idle), .done_o(flash_done), .error_o(flash_fault), .rdata_o(response), .*
    );
    quarc_rot_slots #(.AddrBits(AddrBits)) u_slots (
        .abort_i(flash_abort), .ready_o(slot_ready), .fault_o(slot_fault),
        .start_i(load_i && rom && !started), .grant_i(permit), .ready_data_o(take),
        .load_o(load), .push_o(push), .last_o(last), .words_o(size), .data_o(word_in),
        .source_o(slot), .load_ready_i(accept), .locked_i(locked), .image_fault_i(image_fault),
        .staged_o(staged), .published_o(published), .confirmed_i(confirmed),
        .confirmed_source_i(source_o), .req_o(flash_req), .write_o(flash_write),
        .addr_o(address), .wdata_o(payload), .idle_i(flash_idle), .done_i(flash_done),
        .error_i(flash_fault), .rdata_i(response), .*
    );
    quarc_rot_image #(.AddrBits(AddrBits)) u_image (
        .abort_i(abort_i || halted || factory_i), .start_i(rescue ? load_i && available : load),
        .load_grant_i(permit), .words_i(rescue ? words_i : size),
        .source_i(rescue ? 2'd2 : slot), .valid_i(rescue ? valid_i : push),
        .last_i(rescue ? last_i : last), .data_i(rescue ? data_i : word_in),
        .ready_o(accept), .locked_o(locked), .fault_o(image_fault), .words_o(length_o),
        .rom_enable_i(rom), .app_enable_i(app), .read_i(read_i && enabled),
        .valid_o(valid), .error_o(denied), .data_o(result), .*
    );
endmodule
`default_nettype wire
