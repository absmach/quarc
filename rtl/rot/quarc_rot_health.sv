// SPDX-License-Identifier: CERN-OHL-P-2.0
// Trial watchdog. Only a separate supervisor may supply the check result.
// The application event alone can never authorize confirmation.
`timescale 1ns/1ps
`default_nettype none
module quarc_rot_health #(
    parameter integer TimeoutBits = 17
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire trial_i, progress_i,
    input wire [31:0] attempt_i,
    input wire check_valid_i, check_ok_i,
    input wire [31:0] check_attempt_i,
    output wire check_ready_o, health_valid_o, health_ok_o,
    output wire [31:0] health_attempt_o
);
    typedef enum logic [1:0] {Idle, Watch, Checked} state_t;
    state_t state;
    logic [31:0] attempt;
    logic [TimeoutBits-1:0] elapsed;
    logic progressed;
    wire active = cold_ni && rst_ni && !abort_i && trial_i;
    wire invalid = attempt_i == 0 || (state == Watch && attempt_i != attempt);
    wire expired = &elapsed;
    assign check_ready_o = active && state == Watch && progressed && !expired && !invalid;
    assign health_valid_o = active && state != Checked && (check_valid_i || expired || invalid);
    assign health_ok_o = check_ready_o && check_valid_i && check_ok_i &&
                         check_attempt_i == attempt;
    assign health_attempt_o = state == Idle ? attempt_i : attempt;

    always_ff @(posedge clk_i) begin
        if (!active) begin
            state <= Idle;
            elapsed <= 0;
            progressed <= 0;
            attempt <= 0;
        end else if (health_valid_o) state <= Checked;
        else if (state != Checked) begin
            state <= Watch;
            attempt <= attempt_i;
            elapsed <= elapsed + 1'b1;
            progressed <= progressed || progress_i;
        end
    end
`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        if (past_valid) begin
            if (!active) assert(!health_valid_o && !health_ok_o && !check_ready_o);
            if (health_ok_o) begin
                assert(health_valid_o && progressed && check_valid_i && check_ok_i);
                assert(attempt_i == check_attempt_i && health_attempt_o == attempt_i);
                assert(attempt_i != 0 && !expired && $past(active));
            end
            if ($past(!active)) assert(!health_ok_o && !progressed && elapsed == 0);
            if ($past(active && !health_valid_o && state != Checked)) begin
                assert(elapsed == $past(elapsed) + 1'b1);
                assert(progressed == $past(progressed || progress_i));
                assert(attempt == $past(attempt_i));
            end
            if ($past(active && (health_valid_o || state == Checked)))
                assert(state == Checked && !health_valid_o && !check_ready_o);
            if (active && state != Checked && expired) assert(health_valid_o && !health_ok_o);
            cover(health_ok_o);
            cover(expired && health_valid_o);
        end
    end
`endif
endmodule
`default_nettype wire
