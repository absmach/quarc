// SPDX-License-Identifier: CERN-OHL-P-2.0
// Quarc RoT 0.1.0 draft. All inputs are private hardware signals.
// See docs/rot.md for the verifier, storage and execution contracts.
`default_nettype none
`timescale 1ns/1ps
module quarc_rot_v1 #(
    parameter logic [31:0] MinimumVersion = 1
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire storage_valid_i, storage_error_i, program_ack_i,
    input wire [67:0] bank0_i, bank1_i,
    input wire [1:0] selector_i,
    output wire [1:0] bank_we_o, selector_data_o,
    output wire selector_we_o,
    output wire [67:0] bank_data_o,
    input wire trust_valid_i, pmp_locked_i, ram_locked_i, wipe_done_i,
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
    output logic [3:0] failure_o
);
    typedef enum logic [3:0] {Load, Restore, Idle, Verify, Trial, Healthy,
                              Publish, Run, Halt} phase_t;
    phase_t phase;
    logic [31:0] attempt, version;
    logic [1:0] source;
    logic [255:0] image;
    // Survives run-domain resets. The integration must also flush response
    // queues on cold reset and supply non-repeating, increasing attempt IDs.
    logic [31:0] last_attempt;
    wire live = cold_ni && rst_ni && !abort_i;
    wire storage_ok = storage_valid_i && !storage_error_i;
    wire store_ready, store_fault, store_done, denied, lc_fault;
    wire [1:0] stored_state;
    wire [31:0] stored_floor;
    wire boot_allowed, rejected, committed;
    wire locks = pmp_locked_i && ram_locked_i;
    wire trusted = live && storage_ok && trust_valid_i && !store_fault &&
                   !denied && !lc_fault && lifecycle_o == 2;
    wire policy_ok = trusted && store_ready && stored_state == lifecycle_o;
    wire accept = signature_ok_i && key_allowed_i && version_i >= stored_floor &&
                  version_i != 0 && verdict_attempt_i == attempt &&
                  verdict_source_i == source && verdict_image_i == image;
    wire verdict = verify_ready_o && verdict_valid_i;
    wire publish = healthy_o && commit_i && commit_attempt_i == attempt &&
                   recovery_ok_i && recovery_version_i >= version;
    wire finish = phase == Publish && policy_ok && locks && store_done &&
                  stored_floor == version;

    assign debug_enable_o = 1'b0;
    assign floor_o = store_ready ? stored_floor : 32'hffff_ffff;
    assign rom_enable_o = policy_ok && (phase == Idle || phase == Verify);
    assign start_ready_o = rom_enable_o && phase == Idle && locks && !verdict_valid_i;
    assign verify_ready_o = rom_enable_o && phase == Verify && locks;
    assign trial_o = policy_ok && locks && boot_allowed && phase == Trial;
    assign healthy_o = policy_ok && locks && boot_allowed && phase == Healthy;
    assign confirmed_o = policy_ok && locks && committed && phase == Run;
    assign app_enable_o = trial_o || healthy_o || confirmed_o;

    // Storage must be freshly sensed after abort or loss of validity.
    wire store_n = live && storage_ok && phase != Halt &&
                   (phase != Publish || (trusted && locks));
    policy_store #(.MinimumVersion(MinimumVersion)) u_store (
        .clk(clk_i), .rst_n(store_n), .advance(1'b0), .target(2'b0),
        .confirm(publish), .verified_version(version), .ready(store_ready),
        .fault(store_fault), .done(store_done), .denied(denied),
        .state(stored_state), .version_floor(stored_floor),
        .program_ack(program_ack_i), .bank0(bank0_i), .bank1(bank1_i),
        .selector(selector_i), .bank_we(bank_we_o), .bank_data(bank_data_o),
        .selector_we(selector_we_o), .selector_data(selector_data_o)
    );

    // This profile consumes provisioned state. No runtime provisioning port.
    lifecycle #(.Managed(1)) u_lifecycle (
        .clk(clk_i), .rst_n(live && storage_ok), .restore(store_ready),
        .restored_state(stored_state), .advance(), .state(lifecycle_o),
        .fault(lc_fault), .wipe_req(wipe_req_o), .wipe_done(wipe_done_i),
        .bus_req(1'b0), .bus_we(1'b0), .bus_addr(8'b0), .bus_ack(),
        .bus_err(), .bus_rdata(), .command(8'b0), .allowed(),
        .transition(1'b0), .authorized(1'b0), .clients_idle(1'b0),
        .root_valid(1'b0), .slot_valid(1'b0), .target(2'b0),
        .transition_done(), .transition_err()
    );

    rollback #(.MinimumVersion(MinimumVersion)) u_rollback (
        .clk(clk_i), .rst_n(live && phase != Halt),
        .verdict(verdict), .image_verified(accept), .image_version(version_i),
        .confirm(finish), .boot_allowed(boot_allowed), .rejected(rejected),
        .confirmed(committed), .counter(), .bus_req(1'b0), .bus_we(1'b0),
        .bus_addr(8'b0), .bus_ack(), .bus_err(), .bus_rdata()
    );

    task automatic fail(input logic [3:0] reason);
        begin
            phase <= Halt;
            failure_o <= reason;
        end
    endtask
    always_ff @(posedge clk_i) begin
        if (!cold_ni) last_attempt <= 0;
        if (!live) begin
            phase <= Load;
            failure_o <= 0;
            attempt <= 0;
            version <= 0;
            source <= 0;
            image <= 0;
        end else if (phase != Halt) begin
            if (storage_error_i || store_fault || denied ||
                (phase != Load && !storage_valid_i)) fail(1);
            else if (lc_fault) fail(2);
            else if (rejected) fail(6);
            else if (phase != Load && phase != Restore && !trust_valid_i) fail(3);
            else if (phase >= Verify && !locks) fail(4);
            else if (phase != Load && phase != Restore && phase != Publish &&
                     !policy_ok) fail(2);
            else if ((phase == Idle || phase == Verify) && health_valid_i) fail(7);
            else if (phase >= Idle && phase < Healthy && commit_i) fail(8);
            else case (phase)
                Load: if (store_ready) phase <= Restore;
                Restore: begin
                    if (!store_ready || lifecycle_o != 2 || stored_state != 2) fail(2);
                    else if (trust_valid_i) phase <= Idle;
                end
                Idle: if (start_i) begin
                    if (start_ready_o && attempt_i > last_attempt &&
                        source_i != 3 && image_i != 0) begin
                        attempt <= attempt_i;
                        last_attempt <= attempt_i;
                        source <= source_i;
                        image <= image_i;
                        phase <= Verify;
                    end else fail(5);
                end
                Verify: if (verdict) begin
                    if (accept) begin
                        version <= version_i;
                        phase <= Trial;
                    end else fail(6);
                end
                Trial: if (health_valid_i) begin
                    if (health_attempt_i == attempt && health_ok_i) phase <= Healthy;
                    else fail(7);
                end
                Healthy: if (commit_i) begin
                    if (publish) phase <= Publish;
                    else fail(8);
                end
                Publish: if (store_done) begin
                    if (finish) phase <= Run;
                    else fail(9);
                end
                Run: if (!committed || rejected) fail(9);
                default: fail(9);
            endcase
        end
    end
endmodule
`default_nettype wire
