// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_rot_health;
    logic clk=0, cold=0, rst=1, abort_req=0, trial=0, progress=0, reply=0, ok=1;
    logic [31:0] id=4, tag=4;
    wire ready, valid, passed;
    wire [31:0] reported;
    always #5 clk=!clk;
    quarc_rot_health #(.TimeoutBits(3)) dut (
        .clk_i(clk), .cold_ni(cold), .rst_ni(rst), .abort_i(abort_req),
        .trial_i(trial), .progress_i(progress), .attempt_i(id),
        .check_valid_i(reply), .check_ok_i(ok), .check_attempt_i(tag),
        .check_ready_o(ready), .health_valid_o(valid), .health_ok_o(passed),
        .health_attempt_o(reported)
    );
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic begin_trial;
        trial=0; reply=0; ok=1; id=4; tag=4; tick();
        trial=1; progress=1; tick(); progress=0; #1;
        if (!ready || valid || passed) $fatal(1,"progress alone");
    endtask
    task automatic result(input bit expected);
        #1;
        if (valid!==1 || passed!==expected || reported!==4) $fatal(1,"health result");
        tick();
        if (valid || passed || ready) $fatal(1,"duplicate response");
    endtask
    initial begin
        tick(); cold=1;
        begin_trial(); reply=1; result(1);
        begin_trial(); reply=1; ok=0; result(0);
        begin_trial(); reply=1; tag=3; result(0);
        begin_trial(); id=5; result(0);
        begin_trial(); repeat (6) tick(); reply=1; result(0);
        begin_trial(); repeat (6) tick(); result(0);
        trial=0; tick(); trial=1; reply=1; result(0);
        begin_trial(); abort_req=1; reply=1; #1;
        if (ready || valid || passed) $fatal(1,"abort");
        tick(); abort_req=0; result(0);
        begin_trial(); rst=0; tick(); rst=1; reply=1; result(0);
        $display("PASS: independent health check, attempt binding, timeout and reset");
        $finish;
    end
endmodule
`default_nettype wire
