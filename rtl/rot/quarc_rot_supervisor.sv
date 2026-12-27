// SPDX-License-Identifier: CERN-OHL-P-2.0
// Bind an independent diagnostic to the trial watchdog and selected image source.
`timescale 1ns/1ps
`default_nettype none
module quarc_rot_supervisor #(
    parameter integer TimeoutBits = 17
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire trial_i, progress_i, protected_i, alert_i,
    input wire [31:0] attempt_i,
    input wire [1:0] source_i,
    output wire test_o,
    output wire [31:0] test_attempt_o,
    output wire [1:0] test_source_o,
    input wire result_i, passed_i,
    input wire [31:0] result_attempt_i,
    input wire [1:0] result_source_i,
    output wire health_valid_o, health_ok_o,
    output wire [31:0] health_attempt_o
);
    logic started, issued;
    logic [1:0] source;
    wire ready;
    wire active = cold_ni && rst_ni && !abort_i && trial_i;
    wire safe = protected_i && !alert_i && source_i != 3 && (!started || source == source_i);
    assign test_o = ready && safe && !issued && !result_i;
    assign test_attempt_o = test_o ? attempt_i : 0;
    assign test_source_o = test_o ? source_i : 0;
    always_ff @(posedge clk_i) begin
        if (!active) begin
            started <= 0;
            issued <= 0;
            source <= 0;
        end else begin
            if (!started) source <= source_i;
            started <= 1;
            if (test_o) issued <= 1;
        end
    end
    quarc_rot_health #(.TimeoutBits(TimeoutBits)) watchdog (
        .clk_i(clk_i), .cold_ni(cold_ni), .rst_ni(rst_ni), .abort_i(abort_i),
        .trial_i(trial_i), .progress_i(progress_i), .attempt_i(attempt_i),
        .check_valid_i(result_i || !safe), .check_ready_o(ready),
        .check_ok_i(safe && issued && result_i && passed_i && result_source_i == source),
        .check_attempt_i(result_attempt_i), .health_valid_o(health_valid_o),
        .health_ok_o(health_ok_o), .health_attempt_o(health_attempt_o)
    );
`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        if (past_valid) begin
            if (test_o) assert(active && safe && ready && !issued && !result_i);
            if (health_ok_o) begin
                assert(active && safe && result_i && passed_i && issued && started);
                assert(result_source_i == source_i && result_attempt_i == attempt_i);
                assert(health_valid_o && !test_o);
            end
            if ($past(!active)) assert(!issued && !started);
            if ($past(test_o)) assert(issued && started);
            if (issued) assert(started && $past(active && (test_o || issued)));
            if (active && !safe) assert(!health_ok_o && !test_o);
            cover(health_ok_o && source_i == 2);
            cover(health_valid_o && !health_ok_o && issued);
        end
    end
`endif
endmodule
`default_nettype wire
