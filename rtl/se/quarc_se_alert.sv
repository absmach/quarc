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
    output wire grant, cleanup_done, fatal, escalated
);
    typedef enum logic [2:0] {Boot, Ready, Run, Drain, Locked, Timeout} state_t;
    state_t state;
    logic [TimeoutBits-1:0] age;
    logic fatal_q, clean_q;
    wire critical = platform_fault || entropy_fault;
    wire request = eligible && authorized && owner_valid;
    // The signer already suppresses its outputs on a local fault. Register
    // that fault before removing its grant to avoid a feedback loop.
    assign grant = por_n && state == Run && request && !critical && !fatal_q;
    wire trip = critical || (grant && signer_fault);
    assign escalated = por_n && state == Timeout;
    assign fatal = por_n && (trip || fatal_q || escalated);
    wire complete = clean_q && &clean;
    assign cleanup_done = por_n && !grant && complete &&
                          (state == Ready || state == Locked);
    always_ff @(posedge clk) begin
        if (!por_n) begin
            state <= Boot;
            age <= 0;
            fatal_q <= 0;
            clean_q <= 0;
        end else begin
            fatal_q <= fatal_q || trip;
            clean_q <= !grant && &clean;
            case (state)
                Boot, Drain: begin
                    if (complete) begin
                        age <= 0;
                        if (fatal) state <= Locked;
                        else if (state == Boot || !authorized) state <= Ready;
                        else state <= Locked;
                    end else if (&age) state <= Timeout;
                    else age <= age + 1'b1;
                end
                Ready: if (!complete) state <= Drain;
                       else if (fatal) state <= Locked;
                       else if (request) state <= Run;
                Run: if (!grant || trip) begin
                    state <= Drain;
                    age <= 0;
                    clean_q <= 0;
                end
                // After a revocation require a low authorization sample
                // with all clients clean before accepting another owner.
                Locked: if (!complete) state <= Drain;
                        else if (!fatal && !authorized) state <= Ready;
                Timeout: state <= Timeout;
                default: state <= Timeout;
            endcase
        end
    end
endmodule
`default_nettype wire
