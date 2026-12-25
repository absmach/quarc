// SPDX-License-Identifier: CERN-OHL-P-2.0
// Private factory path. The trusted supervisor authenticates and holds the
// complete job, isolates runtime clients and times out a stalled operation.
`default_nettype none
`timescale 1ns/1ps
module quarc_rot_provision (
    input wire clk_i, rst_ni, abort_i,
    input wire factory_grant_i, isolated_i, prerequisites_ok_i, start_i,
    input wire [255:0] primary_i, backup_i,
    input wire sense_valid_i, sense_error_i, sealed_i,
    input wire [255:0] primary_read_i, backup_read_i,
    input wire [1:0] revoked_i,
    input wire program_ack_i,
    output wire [2:0] program_o,
    output wire [255:0] data_o,
    output wire ready_o, done_o, fault_o
);
    typedef enum logic [3:0] {Drain, Idle, Primary, CheckPrimary, Backup,
                              CheckBackup, Seal, Check, Done, Fault} state_t;
    state_t state;
    logic [255:0] primary, backup;
    wire live = rst_ni && !abort_i;
    wire access_ok = live && factory_grant_i && isolated_i && prerequisites_ok_i &&
                     sense_valid_i && !sense_error_i && revoked_i == 0;
    wire pair_ok = primary_i != 0 && backup_i != 0 && !(&primary_i) &&
                   !(&backup_i) && primary_i != backup_i;
    wire job_ok = access_ok && pair_ok && primary_i == primary && backup_i == backup;
    wire first_ok = primary_read_i == primary;
    wire both_ok = first_ok && backup_read_i == backup;
    wire writable = job_ok && !sealed_i && !start_i;
    // The adapter holds the pre-write snapshot until acknowledging. A new
    // request is issued only when the previous field reads back exactly.
    wire write_primary = state == Primary && writable && primary_read_i == 0 && backup_read_i == 0;
    wire write_backup = state == Backup && writable && first_ok && backup_read_i == 0;
    wire write_seal = state == Seal && writable && both_ok;
    assign program_o = {write_seal,write_backup,write_primary};
    assign data_o = write_primary ? primary : write_backup ? backup : 256'b0;
    assign ready_o = state == Idle && access_ok && !sealed_i && !program_ack_i;
    assign done_o = live && state == Done && job_ok && sealed_i && both_ok &&
                    !program_ack_i && !start_i;
    assign fault_o = live && state == Fault;

    always_ff @(posedge clk_i) begin
        if (!live) begin
            state <= Drain;
            primary <= 0;
            backup <= 0;
        end else if (sense_error_i || (program_ack_i && program_o == 0)) state <= Fault;
        else case (state)
            Drain: if (start_i) state <= Fault;
                   else if (!sense_valid_i) state <= Idle;
            Idle: if (start_i) begin
                primary <= primary_i;
                backup <= backup_i;
                // Resume only from a complete, exact prefix of this job.
                if (!ready_o || !pair_ok) state <= Fault;
                else if (primary_read_i == 0 && backup_read_i == 0) state <= Primary;
                else if (primary_read_i != primary_i) state <= Fault;
                else if (backup_read_i == 0) state <= Backup;
                else if (backup_read_i == backup_i) state <= Seal;
                else state <= Fault;
            end
            Primary: if (!write_primary) state <= Fault;
                     else if (program_ack_i) state <= CheckPrimary;
            CheckPrimary: if (writable && first_ok && backup_read_i == 0) state <= Backup;
                          else state <= Fault;
            Backup: if (!write_backup) state <= Fault;
                    else if (program_ack_i) state <= CheckBackup;
            CheckBackup: if (writable && both_ok) state <= Seal;
                         else state <= Fault;
            Seal: if (!write_seal) state <= Fault;
                  else if (program_ack_i) state <= Check;
            Check: if (job_ok && both_ok && sealed_i && !start_i) state <= Done;
                   else state <= Fault;
            Done: if (done_o) state <= Idle;
                  else state <= Fault;
            default: state <= Fault;
        endcase
    end
`ifdef FORMAL
    logic past_valid = 0;
    logic wrote_first, wrote_second;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!rst_ni);
        if (!live || start_i) begin
            wrote_first <= 0;
            wrote_second <= 0;
        end else if (program_ack_i) begin
            if (program_o[0]) wrote_first <= 1;
            if (program_o[1]) wrote_second <= 1;
        end

        if (|program_o || done_o) begin
            assert(live && isolated_i && factory_grant_i && prerequisites_ok_i);
            assert(sense_valid_i && !sense_error_i && revoked_i == 0 && !start_i);
            assert(pair_ok && primary_i == primary && backup_i == backup);
            assert(!fault_o && !ready_o);
        end
        if (|program_o) assert(!sealed_i && $onehot(program_o));
        if (program_o[0]) assert(primary_read_i == 0 && backup_read_i == 0 && data_o == primary_i);
        if (program_o[1]) assert(primary_read_i == primary_i && backup_read_i == 0 && data_o == backup_i);
        if (program_o[2] || done_o)
            assert(primary_read_i == primary_i && backup_read_i == backup_i);
        if (done_o) assert(sealed_i && !program_ack_i && program_o == 0);

        if (past_valid) begin
            if (!$past(live)) assert(state == Drain);
            if ($past(fault_o) && live) assert(fault_o);
            if ($past(live && program_ack_i && program_o == 0) && live) assert(fault_o);
            if ($past(|program_o && program_ack_i)) assert(program_o == 0);
            if (state == Check) assert($past(program_o[2] && program_ack_i));
            if (state == Done) assert($past(state == Check && sealed_i && job_ok && both_ok));
            if (state >= Primary && state <= Done) begin
                if ($past(state == Idle)) begin
                    assert($past(start_i && ready_o && pair_ok));
                    assert({primary,backup} == $past({primary_i,backup_i}));
                end else begin
                    assert($past(state >= Primary && state < Done));
                    assert({primary,backup} == $past({primary,backup}));
                end
            end
            cover(done_o && wrote_first && wrote_second);
            cover(done_o && !wrote_first && !wrote_second);
            cover(fault_o && $past(state == Check && !sealed_i));
        end
    end
`endif
endmodule
`default_nettype wire
