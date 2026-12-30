// SPDX-License-Identifier: CERN-OHL-P-2.0
// Platform eligibility for SE host negotiation. Credentials and command
// authorization are separate checks. Only cold reset clears a sampled fault.
`timescale 1ns/1ps
`default_nettype none
module quarc_se_admission (
    input wire clk, cold_n, run, confirmed, boot_failed,
    input wire policy_ready, policy_fault,
    input wire [1:0] policy_state, lifecycle_state,
    input wire lifecycle_fault, transition, wipe,
    input wire [2:0] cpu_alert,
    output wire eligible, fault
);
    logic fault_q, armed;
    wire alarm = boot_failed || policy_fault || lifecycle_fault || |cpu_alert;
    wire qualified = cold_n && run && confirmed && policy_ready &&
                     policy_state == 2'd2 && lifecycle_state == 2'd2 &&
                     !transition && !wipe;
    assign fault = cold_n && (alarm || fault_q);
    assign eligible = qualified && armed && !fault;

    // Require a complete qualified cycle before opening. Revoke immediately.
    always_ff @(posedge clk) begin
        fault_q <= fault;
        armed <= qualified && !fault;
    end

`ifdef FORMAL
    logic past_valid = 0;
    always @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_n);
        else begin
            if (eligible) begin
                assert(cold_n && run && confirmed && policy_ready);
                assert(policy_state == 2 && lifecycle_state == 2 && !transition && !wipe);
                assert(!boot_failed && !policy_fault && !lifecycle_fault && cpu_alert == 0);
                assert(!fault && $past(qualified && !fault));
            end
            if (cold_n && (alarm || $past(fault))) assert(fault && !eligible);
            if (!$past(cold_n)) assert(!eligible && !fault_q);
            if (qualified && !alarm && $past(qualified && !fault)) assert(eligible);
        end
    end
`endif
endmodule
`default_nettype wire
