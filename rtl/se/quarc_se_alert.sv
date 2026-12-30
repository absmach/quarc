// SPDX-License-Identifier: CERN-OHL-P-2.0
// Cold-start scrub, host revocation and cleanup deadline. All clients
// remain clocked while isolated. Only cold reset clears a fatal alert.
`timescale 1ns/1ps
`default_nettype none
module quarc_se_alert #(
    parameter integer TimeoutBits = 20
) (
    input wire clk, por_n, authorized, eligible, owner_valid,
    input wire platform_fault, entropy_fault, signer_fault,
    input wire [4:0] clean,
    input wire ram_clean, rma,
    output wire hold,
    output wire grant, cleanup_done, fatal, escalated
);
    typedef enum logic [2:0] {Boot, Ready, Run, Drain, Locked, Timeout} state_t;
    state_t state;
    logic [TimeoutBits-1:0] age;
    logic fatal_q, clean_q, initial_boot;
    wire critical = platform_fault || entropy_fault;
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
    wire complete = clean_q && &clean && ram_clean;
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
            clean_q <= hold && ram_clean && &clean;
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
