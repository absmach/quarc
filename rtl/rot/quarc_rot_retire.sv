// SPDX-License-Identifier: CERN-OHL-P-2.0
// Private maintenance path. A trusted supervisor owns authorization,
// evidence freshness, isolation and the physical programming timeout.
`default_nettype none
`timescale 1ns/1ps
module quarc_rot_retire (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire grant_i, isolated_i, start_i,
    input wire [1:0] retire_i,
    input wire sense_valid_i, sense_error_i, sealed_i,
    input wire [255:0] primary_i, backup_i,
    input wire [1:0] revoked_i,
    input wire policy_valid_i,
    input wire [1:0] lifecycle_i,
    input wire [31:0] floor_i,
    input wire release_ok_i, recovery_ok_i,
    input wire [255:0] release_signer_i, recovery_signer_i,
    input wire [31:0] release_version_i, recovery_version_i,
    input wire program_ack_i,
    output wire [1:0] program_o,
    output wire ready_o, done_o, fault_o
);
    // A standalone sequencer has no storage arbiter to pin the identities.
    logic [255:0] primary, backup;
    always_ff @(posedge clk_i) begin
        if (start_i && ready_o) begin
            primary <= primary_i;
            backup <= backup_i;
        end
    end
    quarc_rot_retire_engine engine (.*);
endmodule

// The integrated configuration supplies the same frozen comparison values
// from the shared reader. Never feed live sense inputs back as the reference.
/* verilator lint_off DECLFILENAME */
module quarc_rot_retire_engine (
    input wire [255:0] primary, backup,
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire grant_i, isolated_i, start_i,
    input wire [1:0] retire_i,
    input wire sense_valid_i, sense_error_i, sealed_i,
    input wire [255:0] primary_i, backup_i,
    input wire [1:0] revoked_i,
    input wire policy_valid_i,
    input wire [1:0] lifecycle_i,
    input wire [31:0] floor_i,
    input wire release_ok_i, recovery_ok_i,
    input wire [255:0] release_signer_i, recovery_signer_i,
    input wire [31:0] release_version_i, recovery_version_i,
    input wire program_ack_i,
    output wire [1:0] program_o,
    output wire ready_o, done_o, fault_o
);
/* verilator lint_on DECLFILENAME */
    typedef enum logic [2:0] {Drain, Idle, Program, Check, Done, Fault} state_t;
    state_t state;
    logic [1:0] target;
    logic [31:0] minimum, release_version, recovery_version;
    // Once a pulse could have reached the adapter, require cold recovery
    // before considering any further programming, even after a lost reply.
    logic issued;
    wire live = cold_ni && rst_ni && !abort_i;
    wire access_ok = live && grant_i && isolated_i && policy_valid_i &&
                     lifecycle_i == 2 && floor_i != 0 && sense_valid_i &&
                     !sense_error_i && sealed_i && primary_i != backup_i &&
                     primary_i != 0 && backup_i != 0 && !(&primary_i) && !(&backup_i);
    wire [255:0] survivor = retire_i == 1 ? backup_i : primary_i;
    wire eligible = access_ok && (retire_i == 1 || retire_i == 2) &&
                    release_ok_i && recovery_ok_i &&
                    release_signer_i == survivor && recovery_signer_i == survivor &&
                    release_version_i >= floor_i && recovery_version_i >= release_version_i;
    wire stable_job = eligible && !start_i && target == retire_i &&
                      primary == primary_i && backup == backup_i && minimum == floor_i &&
                      release_version == release_version_i && recovery_version == recovery_version_i;
    assign ready_o = state == Idle && access_ok && !issued && revoked_i == 0 && !program_ack_i;
    assign program_o = state == Program && stable_job && revoked_i == 0 ? target : 2'b00;
    assign done_o = state == Done && stable_job && revoked_i == target && !program_ack_i;
    assign fault_o = live && state == Fault;

    always_ff @(posedge clk_i) begin
        if (!cold_ni) issued <= 0;
        else if (|program_o || (sense_valid_i && !sense_error_i && |revoked_i)) issued <= 1;

        if (!live) state <= Drain;
        else if (sense_error_i || (program_ack_i && program_o == 0)) state <= Fault;
        else case (state)
            Drain: if (start_i) state <= Fault;
                   else if (!sense_valid_i) state <= Idle;
            Idle: if (start_i) begin
                if (ready_o && eligible) begin
                    target <= retire_i;
                    minimum <= floor_i;
                    release_version <= release_version_i;
                    recovery_version <= recovery_version_i;
                    state <= Program;
                end else state <= Fault;
            end
            Program: if (program_o == 0) state <= Fault;
                     else if (program_ack_i) state <= Check;
            Check: if (stable_job && revoked_i == target) state <= Done;
                   else state <= Fault;
            Done: if (done_o) state <= Idle;
                  else state <= Fault;
            default: state <= Fault;
        endcase
    end

`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        if (|program_o || done_o) begin
            assert(live && grant_i && isolated_i && policy_valid_i && lifecycle_i == 2);
            assert(sealed_i && sense_valid_i && !sense_error_i);
            assert(release_ok_i && recovery_ok_i && floor_i != 0);
            assert(release_version_i >= floor_i && recovery_version_i >= release_version_i);
            assert(release_signer_i == recovery_signer_i);
            assert((target == 1 && release_signer_i == backup_i && release_signer_i != primary_i) ||
                   (target == 2 && release_signer_i == primary_i && release_signer_i != backup_i));
            assert(!fault_o && !ready_o && target == retire_i);
        end
        if (|program_o) assert(program_o == target && revoked_i == 0);
        if (done_o) assert(revoked_i == target && !program_ack_i && program_o == 0);
        if (past_valid) begin
            if ($past(issued && cold_ni)) assert(issued);
            if ($past(|program_o)) assert(issued);
            if (issued && |program_o) assert($past(program_o) == program_o && !$past(program_ack_i));
            if ($past(fault_o) && live) assert(fault_o);
            if ($past(live && program_ack_i && program_o == 0) && live) assert(fault_o);
            if (state == Program && $past(state) != Program) begin
                assert($past(start_i && ready_o && eligible && !issued));
                assert({target,primary,backup,minimum,release_version,recovery_version} ==
                       $past({retire_i,primary_i,backup_i,floor_i,release_version_i,recovery_version_i}));
            end
            if (state == Program && $past(state) == Program)
                assert($past(|program_o && !program_ack_i));
            if (state == Check) assert($past(|program_o && program_ack_i));
            if (state == Done) assert($past(state == Check && stable_job && revoked_i == target));
            if ((state == Program && $past(state) == Program) || state == Check || state == Done)
                assert({target,primary,backup,minimum,release_version,recovery_version} ==
                       $past({target,primary,backup,minimum,release_version,recovery_version}));
            cover(done_o && revoked_i == 1);
            cover(done_o && revoked_i == 2);
            cover(fault_o && $past(state == Check && revoked_i == 0));
        end
    end
`endif
endmodule
`default_nettype wire
