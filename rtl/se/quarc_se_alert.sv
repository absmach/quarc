// SPDX-License-Identifier: CERN-OHL-P-2.0
// Cold-start scrub, host revocation and cleanup deadline. All clients
// remain clocked while isolated. Only cold reset clears a fatal alert.
`timescale 1ns/1ps
`default_nettype none
module quarc_se_alert #(
    parameter integer TimeoutBits = 20,
    parameter bit HasStorage = 1
) (
    input wire clk, por_n, authorized, eligible, owner_valid,
    input wire platform_fault, entropy_fault, signer_fault,
    input wire [4:0] clean,
    input wire ram_clean, rma,
    input wire retire_allowed, storage_ack, storage_fault,
    output wire storage_req, storage_retire,
    output wire hold,
    output wire grant, cleanup_done, fatal, escalated
);
    typedef enum logic [2:0] {Boot, Ready, Run, Drain, Locked, Timeout} state_t;
    state_t state;
    logic [TimeoutBits-1:0] age;
    logic fatal_q, clean_q, initial_boot;
    // A storage backend drops its working keys on every hold. Only a
    // validated RMA may also retire the durable binding. Drain an old
    // acknowledgement before asking, including on a change of scope.
    typedef enum logic [2:0] {Arm, Ask, Confirm, ReturnLow, Done} storage_t;
    storage_t storage;
    logic retire_q, failed_q;
    wire failed = HasStorage && (storage_fault || failed_q);
    wire scope_ok = retire_q == rma && (!rma || retire_allowed);
    wire active = HasStorage && por_n && hold && !escalated && !failed && scope_ok;
    assign storage_req = active && (storage == Ask || storage == Confirm);
    assign storage_retire = storage_req && retire_q;
    wire storage_clean = !HasStorage || (active && storage == Done && !storage_ack);
    always_ff @(posedge clk) begin
        failed_q <= por_n && failed;
        retire_q <= rma;
        if (!active) storage <= Arm;
        else case (storage)
            Arm: if (!storage_ack) storage <= Ask;
            Ask: if (storage_ack) storage <= Confirm;
            Confirm: if (storage_ack) storage <= ReturnLow;
                     else storage <= Ask;
            ReturnLow: if (!storage_ack) storage <= Done;
            Done: if (storage_ack) storage <= Arm;
            default: storage <= Arm;
        endcase
    end

    wire critical = platform_fault || entropy_fault || failed;
    wire request = eligible && authorized && owner_valid && !rma;
    // The signer already suppresses its outputs on a local fault. Register
    // that fault before removing its grant to avoid a feedback loop.
    assign grant = por_n && state == Run && request && !critical && !fatal_q;
    wire trip = critical || (grant && signer_fault);
    assign escalated = por_n && state == Timeout;
    assign fatal = por_n && (trip || fatal_q || escalated);
    // Hold covers the overwrite and readback. Ready releases the boot
    // guard to remeasure ROM before eligibility can return.
    assign hold = state != Ready && state != Run;
    wire complete = clean_q && &clean && ram_clean && storage_clean;
    assign cleanup_done = por_n && !grant && complete &&
                          state == Locked;
    always_ff @(posedge clk) begin
        if (!por_n) begin
            state <= Boot;
            initial_boot <= 1;
            age <= 0;
            fatal_q <= 0;
            clean_q <= 0;
        end else begin
            fatal_q <= fatal_q || trip;
            clean_q <= hold && ram_clean && &clean && storage_clean;
            case (state)
                Boot, Drain: begin
                    if (complete) begin
                        age <= 0;
                        state <= Locked;
                    end else if (&age) state <= Timeout;
                    else age <= age + 1'b1;
                end
                Ready: if (!(&clean) || fatal || rma) state <= Drain;
                       else if (request) state <= Run;
                Run: if (!grant || trip) begin
                    state <= Drain;
                    age <= 0;
                    clean_q <= 0;
                end
                // After a revocation require a low authorization sample
                // with all clients clean before accepting another owner.
                Locked: if (!complete) state <= Drain;
                        else if (!fatal && !rma && (initial_boot || !authorized)) begin
                            state <= Ready;
                            initial_boot <= 0;
                        end
                Timeout: state <= Timeout;
                default: state <= Timeout;
            endcase
        end
    end
endmodule
`default_nettype wire
