// SPDX-License-Identifier: CERN-OHL-P-2.0
// One authenticated retirement job across boot-client isolation and fresh sense.
`timescale 1ns/1ps
`default_nettype none
module quarc_rot_maintenance (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire capture_i, grant_i, isolated_i, protected_i,
    input wire [31:0] attempt_i, media_epoch_i,
    input wire [1:0] retire_i,
    input wire policy_valid_i,
    input wire [1:0] lifecycle_i,
    input wire [31:0] floor_i,
    input wire [255:0] pair_signer_i,
    input wire [31:0] pair_attempt_i, pair_recovery_version_i, confirmed_floor_i,
    input wire sense_valid_i, sense_error_i, sealed_i,
    input wire [255:0] primary_i, backup_i,
    input wire [1:0] revoked_i,
    input wire storage_ready_i, storage_done_i, storage_fault_i,
    output wire isolate_o, enable_o, start_o, done_o, fault_o,
    output wire [255:0] signer_o,
    output wire [31:0] recovery_version_o
);
    typedef enum logic [2:0] {Drain, Idle, Quiesce, Sense, Launch, Run, Complete, Halt} state_t;
    state_t state;
    logic [255:0] primary, backup;
    logic [31:0] attempt, epoch, minimum, recovery;
    logic [1:0] target;
    wire live = cold_ni && rst_ni && !abort_i;
    wire authorized = grant_i && protected_i && policy_valid_i &&
                      lifecycle_i == 2 && floor_i != 0 && !sense_error_i;
    wire eligible = authorized && !isolated_i && sense_valid_i && sealed_i &&
                    revoked_i == 0 && primary_i != backup_i &&
                    primary_i != 0 && backup_i != 0 && !(&primary_i) && !(&backup_i) &&
                    pair_attempt_i == attempt_i && confirmed_floor_i == floor_i &&
                    pair_recovery_version_i >= floor_i &&
                    ((retire_i == 1 && pair_signer_i == backup_i) ||
                     (retire_i == 2 && pair_signer_i == primary_i));
    wire held = authorized && !capture_i && attempt == attempt_i && target == retire_i &&
                epoch == media_epoch_i && minimum == floor_i;
    // The adapter drains validity between owners. Compare every valid sample.
    wire matching = sealed_i && primary == primary_i && backup == backup_i &&
                    (revoked_i == 0 || (state == Run && revoked_i == target));
    wire safe = held && (!sense_valid_i || matching);
    assign isolate_o = live && state != Idle && state != Drain;
    assign enable_o = live && safe && isolated_i &&
                      (state == Sense || ((state == Launch || state == Run) && sense_valid_i));
    assign start_o = enable_o && state == Launch;
    assign signer_o = enable_o ? (target == 1 ? backup : primary) : 0;
    assign recovery_version_o = enable_o ? recovery : 0;
    assign done_o = enable_o && state == Run && storage_done_i &&
                    !storage_fault_i && revoked_i == target;
    assign fault_o = live && state == Halt;

    always_ff @(posedge clk_i) begin
        if (!live) state <= Drain;
        else case (state)
            Drain: if (!capture_i && !grant_i) state <= Idle;
            Idle: if (capture_i) begin
                if (eligible) begin
                    primary <= primary_i;
                    backup <= backup_i;
                    attempt <= attempt_i;
                    epoch <= media_epoch_i;
                    minimum <= floor_i;
                    recovery <= pair_recovery_version_i;
                    target <= retire_i;
                    state <= Quiesce;
                end else state <= Halt;
            end
            Quiesce: if (!safe) state <= Halt;
                     else if (isolated_i && !sense_valid_i) state <= Sense;
            Sense: if (!enable_o || storage_fault_i || storage_done_i) state <= Halt;
                   else if (sense_valid_i && storage_ready_i) state <= Launch;
            Launch: if (start_o && storage_ready_i && !storage_fault_i && !storage_done_i) state <= Run;
                    else state <= Halt;
            Run: if (!enable_o || storage_fault_i) state <= Halt;
                 else if (done_o) state <= Complete;
                 else if (storage_done_i) state <= Halt;
            Complete: state <= Complete;
            default: state <= Halt;
        endcase
    end

`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        if (past_valid) begin
            if ($past(!live)) assert(state == Drain);
            if ($past(live && state == Halt)) assert(state == Halt);
            if ($past(live && state == Complete)) assert(state == Complete);
            if (state == Quiesce && $past(state) != Quiesce) begin
                assert($past(live && state == Idle && capture_i && eligible));
                assert({primary,backup,attempt,epoch,minimum,recovery,target} ==
                       $past({primary_i,backup_i,attempt_i,media_epoch_i,floor_i,pair_recovery_version_i,retire_i}));
            end
            if (state == Sense && $past(state) != Sense)
                assert($past(state == Quiesce && isolated_i && !sense_valid_i && safe));
            if (state == Launch) assert($past(state == Sense && enable_o && sense_valid_i && storage_ready_i));
            if (state == Run && $past(state) != Run) assert($past(start_o && storage_ready_i));
            if (state == Sense || state == Launch || state == Run || (state == Quiesce && $past(state) == Quiesce))
                assert({primary,backup,attempt,epoch,minimum,recovery,target} ==
                       $past({primary,backup,attempt,epoch,minimum,recovery,target}));
            if (state == Quiesce || state == Sense || state == Launch || state == Run) begin
                assert(target == 1 || target == 2);
                assert(minimum != 0 && recovery >= minimum && primary != backup);
            end
            if (enable_o) begin
                assert(isolate_o && isolated_i && authorized && !capture_i);
                assert(media_epoch_i == epoch && attempt_i == attempt && retire_i == target);
                assert(floor_i == minimum && recovery_version_o >= floor_i);
                assert((target == 1 && signer_o == backup) || (target == 2 && signer_o == primary));
                if (sense_valid_i) assert(matching);
            end else assert({signer_o,recovery_version_o} == 0);
            if (start_o) assert(enable_o && sense_valid_i && revoked_i == 0);
            if (done_o) assert(enable_o && storage_done_i && !storage_fault_i && revoked_i == target);
            if ($past(live && state == Run && !safe)) assert(state == Halt);
            if (!cold_ni || !rst_ni || abort_i) assert(!(isolate_o || enable_o || start_o || done_o || fault_o));
            if (state == Idle || state == Drain) assert(!isolate_o);
            if (state == Idle && $past(state) != Idle) assert($past(!capture_i && !grant_i));
            if ($past(live && state == Sense && (storage_fault_i || storage_done_i))) assert(state == Halt);
            cover(done_o && recovery_version_o == floor_i);
            cover(done_o && target == 1);
            cover(done_o && target == 2);
            cover(fault_o && $past(state == Run && media_epoch_i != epoch));
        end
    end
`endif
endmodule
`default_nettype wire
