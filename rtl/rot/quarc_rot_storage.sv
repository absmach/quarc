// SPDX-License-Identifier: CERN-OHL-P-2.0
// One private signing-anchor adapter. Reset or abort between owners.
`default_nettype none
`timescale 1ns/1ps
module quarc_rot_storage (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    // One-hot session request: runtime, manufacturing, retirement.
    input wire [2:0] request_i,
    input wire isolated_i, factory_grant_i, prerequisites_ok_i, retire_grant_i, start_i,
    input wire [255:0] new_primary_i, new_backup_i,
    input wire [1:0] retire_i,
    input wire policy_valid_i,
    input wire [1:0] lifecycle_i,
    input wire [31:0] floor_i,
    input wire release_ok_i, recovery_ok_i,
    input wire [255:0] signer_i, recovery_signer_i,
    input wire [31:0] release_version_i, recovery_version_i,
    output wire sense_req_o,
    input wire sense_valid_i, sense_error_i, sealed_i,
    input wire [255:0] primary_i, backup_i,
    input wire [1:0] revoked_i,
    input wire program_ack_i,
    // Bits 0..4: primary, backup, seal, retire primary, retire backup.
    output wire [4:0] program_o,
    output wire [255:0] data_o,
    output wire ready_o, done_o, fault_o,
    output wire trust_valid_o, key_allowed_o, recovery_key_allowed_o
);
    localparam logic [2:0] Runtime=1, Factory=2, Retire=4;
    typedef enum logic [2:0] {Drain, SelectOwner, Prepare, Active, Halt} state_t;
    state_t state;
    logic [2:0] owner;
    wire live = cold_ni && rst_ni && !abort_i;
    wire requested = request_i == Runtime || request_i == Factory || request_i == Retire;
    wire authorized = request_i == Runtime ||
        (isolated_i && policy_valid_i &&
         ((request_i == Factory && lifecycle_i == 0 && factory_grant_i && prerequisites_ok_i) ||
          (request_i == Retire && lifecycle_i == 2 && retire_grant_i)));
    wire selected = live && requested && authorized && request_i == owner && !sense_error_i;
    wire active = selected && state == Active;
    wire enable = selected && (state == Prepare || state == Active);
    // Carry the sealed identity and expected retirement across owner changes.
    // Once a retirement may have reached the macro, a stale zero mask must
    // never permit a warm restart. The old mask is legal during the write.
    wire pinned;
    wire [255:0] primary, backup;
    logic [1:0] required_mask;
    wire same_pair = sealed_i && primary == primary_i && backup == backup_i;
    wire runtime = enable && owner == Runtime && !start_i && !program_ack_i;
    wire factory = enable && owner == Factory;
    wire retirement = enable && owner == Retire;
    wire reader_req, reader_fault, trust, allowed, recovery_allowed;
    wire factory_ready, factory_done, factory_fault;
    wire retire_ready, retire_done, retire_fault;
    wire [2:0] factory_op;
    wire [1:0] retire_op;
    wire [255:0] factory_data;
    wire child_fault = reader_fault || factory_fault || retire_fault;
    wire inconsistent = active && sense_valid_i &&
        ((pinned && !same_pair) ||
         ((owner != Retire || retire_op == 0) && (revoked_i & required_mask) != required_mask));
    wire valid = active && sense_valid_i;
    assign sense_req_o = active && (owner != Runtime || reader_req);
    assign program_o = active && (!pinned || same_pair) ? {retire_op,factory_op} : 0;
    assign data_o = |program_o[1:0] ? factory_data : 0;
    assign ready_o = active && !inconsistent && (factory_ready || retire_ready);
    assign done_o = active && !inconsistent && (factory_done || retire_done);
    assign trust_valid_o = active && runtime && !inconsistent && trust;
    assign key_allowed_o = trust_valid_o && allowed;
    assign recovery_key_allowed_o = trust_valid_o && recovery_allowed;
    assign fault_o = live && (state == Halt || sense_error_i || child_fault || inconsistent);

    always_ff @(posedge clk_i) begin
        if (!cold_ni) required_mask <= 0;
        else if (valid && sealed_i)
            required_mask <= required_mask | revoked_i | program_o[4:3];
    end

    always_ff @(posedge clk_i) begin
        if (!live) begin
            state <= Drain;
            owner <= 0;
        end else if (sense_error_i || child_fault || inconsistent || (program_ack_i && program_o == 0) ||
                     (start_i && !ready_o)) state <= Halt;
        else case (state)
            Drain: if (!sense_valid_i) state <= SelectOwner;
            SelectOwner: if (sense_valid_i) state <= Halt;
                         else if (request_i != 0) begin
                             if (requested && authorized) begin
                                 owner <= request_i;
                                 state <= Prepare;
                             end else state <= Halt;
                         end
            // Give the selected child a full edge with sense validity low.
            Prepare: if (selected && !sense_valid_i) state <= Active;
                     else state <= Halt;
            Active: if (!selected) state <= Halt;
            default: state <= Halt;
        endcase
    end

    quarc_rot_anchor_reader reader (
        .pin_sealed_i(1'b1), .pinned(pinned), .primary(primary), .backup(backup),
        .clk_i(clk_i), .cold_ni(cold_ni), .rst_ni(runtime), .abort_i(abort_i),
        .sense_req_o(reader_req), .sense_valid_i(valid), .sense_error_i(sense_error_i),
        .sealed_i(sealed_i), .primary_i(primary_i), .backup_i(backup_i), .revoked_i(revoked_i),
        .signer_i(signer_i), .recovery_signer_i(recovery_signer_i),
        .trust_valid_o(trust), .key_allowed_o(allowed),
        .recovery_key_allowed_o(recovery_allowed), .fault_o(reader_fault)
    );
    quarc_rot_provision provision (
        .clk_i(clk_i), .rst_ni(factory), .abort_i(abort_i),
        .factory_grant_i(factory_grant_i), .isolated_i(isolated_i),
        .prerequisites_ok_i(prerequisites_ok_i), .start_i(start_i),
        .primary_i(new_primary_i), .backup_i(new_backup_i),
        .sense_valid_i(valid), .sense_error_i(sense_error_i), .sealed_i(sealed_i),
        .primary_read_i(primary_i), .backup_read_i(backup_i), .revoked_i(revoked_i),
        .program_ack_i(program_ack_i && factory), .program_o(factory_op), .data_o(factory_data),
        .ready_o(factory_ready), .done_o(factory_done), .fault_o(factory_fault)
    );
    quarc_rot_retire_engine retire (
        .primary(primary), .backup(backup),
        .clk_i(clk_i), .cold_ni(cold_ni), .rst_ni(retirement), .abort_i(abort_i),
        .grant_i(retire_grant_i), .isolated_i(isolated_i), .start_i(start_i),
        .retire_i(retire_i), .sense_valid_i(valid), .sense_error_i(sense_error_i),
        .sealed_i(sealed_i), .primary_i(primary_i), .backup_i(backup_i), .revoked_i(revoked_i),
        .policy_valid_i(policy_valid_i), .lifecycle_i(lifecycle_i), .floor_i(floor_i),
        .release_ok_i(release_ok_i), .recovery_ok_i(recovery_ok_i),
        .release_signer_i(signer_i), .recovery_signer_i(recovery_signer_i),
        .release_version_i(release_version_i), .recovery_version_i(recovery_version_i),
        .program_ack_i(program_ack_i && retirement), .program_o(retire_op),
        .ready_o(retire_ready), .done_o(retire_done), .fault_o(retire_fault)
    );
`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        assert($onehot0({runtime,factory,retirement}));
        assert($onehot0(program_o));
        if (trust_valid_o || key_allowed_o || recovery_key_allowed_o) begin
            assert(live && request_i == Runtime && runtime && sense_req_o && sense_valid_i);
            assert(sealed_i && !fault_o && !ready_o && !done_o && program_o == 0);
            assert(pinned && primary == primary_i && backup == backup_i);
            assert((revoked_i & required_mask) == required_mask);
        end
        if (ready_o || done_o || |program_o) begin
            assert(live && isolated_i && policy_valid_i && !trust_valid_o);
            assert(sense_req_o && sense_valid_i && !sense_error_i && !fault_o);
            assert((factory && lifecycle_i == 0 && factory_grant_i && prerequisites_ok_i) ||
                   (retirement && lifecycle_i == 2 && retire_grant_i));
        end
        if (|program_o[2:0]) assert(factory && !sealed_i && !pinned);
        if (|program_o[4:3]) assert(retirement && sealed_i && revoked_i == 0);
        if (|program_o[4:3] || (done_o && retirement)) begin
            assert(pinned && same_pair);
            assert(release_ok_i && recovery_ok_i && signer_i == recovery_signer_i);
            assert((retire_i == 1 && signer_i == backup && signer_i != primary) ||
                   (retire_i == 2 && signer_i == primary && signer_i != backup));
        end
        if (data_o != 0) assert(|program_o[1:0]);
        if (past_valid) begin
            if ($past(cold_ni)) begin
                if ($past(valid && sealed_i && !pinned))
                    assert(pinned && {primary,backup} == $past({primary_i,backup_i}));
                if ($past(pinned)) assert(pinned && {primary,backup} == $past({primary,backup}));
                assert((required_mask & $past(required_mask)) == $past(required_mask));
                assert((required_mask & $past(program_o[4:3])) == $past(program_o[4:3]));
            end
            if ($past(live && state == Active && request_i != owner) && live) assert(fault_o);
            if ($past(fault_o) && live) assert(fault_o);
            if (state == Active) begin
                assert($past(state == Active || (state == Prepare && !sense_valid_i)));
                assert(owner == $past(owner));
            end
            cover(trust_valid_o && key_allowed_o);
            cover(done_o && factory);
            cover(done_o && retirement);
            cover(fault_o && $past(live && state == Active && request_i != owner));
        end
    end
`endif
endmodule
`default_nettype wire
