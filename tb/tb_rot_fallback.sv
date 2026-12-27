// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_rot_fallback;
    logic clk=0, cold=0, rst=1, abort_req=0;
    logic slot_ready=0, slot_fault=0, bad_ram=0, bad_policy=0;
    logic ready=0, trial=0;
    logic [1:0] source=0;
    logic [3:0] failure=0;
    wire slot_start, rescue_start, rescue, start, flush, halt;
    wire [31:0] attempt;
    always #5 clk=!clk;
    quarc_rot_fallback #(.TimeoutBits(3)) dut (
        .clk_i(clk), .cold_ni(cold), .rst_ni(rst), .abort_i(abort_req),
        .slot_ready_i(slot_ready), .slot_fault_i(slot_fault), .image_fault_i(bad_ram),
        .policy_fault_i(bad_policy), .ready_i(ready), .trial_i(trial),
        .source_i(source), .failure_i(failure), .slot_start_o(slot_start),
        .rescue_start_o(rescue_start), .rescue_o(rescue), .start_o(start),
        .attempt_o(attempt), .flush_o(flush), .halt_o(halt)
    );
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic reset;
        cold=0; rst=1; abort_req=0; slot_ready=0; slot_fault=0; bad_ram=0;
        bad_policy=0; ready=0; trial=0; source=0; failure=0; tick();
        cold=1; #1;
        if (halt || rescue || flush || attempt!=1) $fatal(1,"cold reset");
    endtask
    task automatic preferred;
        reset();
        slot_ready=1; tick();
        if (!slot_start) $fatal(1,"missing slot start");
        tick(); slot_ready=0; ready=1; source=1; #1;
        if (!start || attempt!=1) $fatal(1,"preferred start");
        tick(); ready=0;
    endtask
    task automatic fallback;
        if (!flush || halt || start || rescue_start) $fatal(1,"retry barrier");
        tick();
        if (flush || !rescue || !rescue_start || attempt!=2) $fatal(1,"rescue load");
        tick(); source=2; ready=1; #1;
        if (!start || attempt!=2 || slot_start || rescue_start) $fatal(1,"rescue start");
        tick(); ready=0;
    endtask
    task automatic stopped;
        repeat (12) begin
            if (!halt || !flush || slot_start || start || rescue_start) $fatal(1,"halt");
            tick();
        end
    endtask
    initial begin
        preferred(); trial=1; tick(); trial=0;
        repeat (12) begin
            if (flush || start || rescue_start || slot_start) $fatal(1,"trial restarted");
            tick();
        end
        failure=6; tick(); stopped();
        preferred(); failure=6; tick(); failure=0; fallback();
        failure=6; tick(); failure=0; stopped();
        reset(); slot_fault=1; tick(); slot_fault=0; fallback();
        trial=1; tick(); trial=0; tick();
        if (!rescue || halt || start) $fatal(1,"rescue trial");
        reset(); bad_policy=1; slot_fault=1; tick(); stopped();
        preferred(); bad_ram=1; failure=6; tick(); stopped();
        preferred(); failure=4; tick(); stopped();
        reset(); slot_ready=1; repeat (2) tick();
        source=2; ready=1; #1;
        if (start) $fatal(1,"wrong source");
        tick(); stopped();
        reset(); repeat (8) tick(); stopped();
        reset(); slot_fault=1; tick(); slot_fault=0; tick(); repeat (8) tick(); stopped();
        preferred(); rst=0; tick(); rst=1; stopped();
        preferred(); abort_req=1; tick(); abort_req=0; stopped();
        $display("PASS: cold fallback, source binding, attempt limits, timeout and fault isolation");
        $finish;
    end
endmodule
`default_nettype wire
