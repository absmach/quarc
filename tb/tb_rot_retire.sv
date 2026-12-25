// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns/1ps
module tb_rot_retire;
    logic clk=0, cold_n=0, rst_n=0, abort_req=0, grant=1, isolated=1, start=0;
    logic sensed=0, err=0, sealed=1, policy=1, release_ok=1, recovery_ok=1;
    logic [1:0] target=1, retired=0, lifecycle=2;
    logic [255:0] primary=7, backup=11, signer=11, recovery=11;
    logic [31:0] minimum=3, version=4, fallback=4;
    logic ack=0, drop=0, lost=0, run=0;
    wire [1:0] op;
    wire ready, done, fault, req, trust, allow_a, allow_b, reader_fault;
    always #5 clk=!clk;
    quarc_rot_retire dut (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(rst_n), .abort_i(abort_req),
        .grant_i(grant), .isolated_i(isolated), .start_i(start), .retire_i(target),
        .sense_valid_i(sensed), .sense_error_i(err), .sealed_i(sealed),
        .primary_i(primary), .backup_i(backup), .revoked_i(retired),
        .policy_valid_i(policy), .lifecycle_i(lifecycle), .floor_i(minimum),
        .release_ok_i(release_ok), .recovery_ok_i(recovery_ok),
        .release_signer_i(signer), .recovery_signer_i(recovery),
        .release_version_i(version), .recovery_version_i(fallback),
        .program_ack_i(ack), .program_o(op), .ready_o(ready), .done_o(done), .fault_o(fault)
    );
    quarc_rot_anchors reader (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(run), .abort_i(1'b0),
        .sense_req_o(req), .sense_valid_i(req), .sense_error_i(err),
        .sealed_i(sealed), .primary_i(primary), .backup_i(backup), .revoked_i(retired),
        .signer_i(primary), .recovery_signer_i(backup),
        .trust_valid_o(trust), .key_allowed_o(allow_a),
        .recovery_key_allowed_o(allow_b), .fault_o(reader_fault)
    );
    always @(posedge clk) if (|op) begin
        if (run || !isolated || !grant || retired != 0 || op != target || op == 3)
            $fatal(1,"unsafe pulse");
        if ((ack || lost) && !drop) retired <= retired | op;
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic launch(input logic cold);
        rst_n=0; cold_n=!cold; tick(); cold_n=1; rst_n=1;
        sensed=1; repeat(2) tick();
        if (ready || |op) $fatal(1,"stale sense");
        sensed=0; tick(); sensed=1; tick();
        start=1; tick(); start=0; #1;
    endtask
    task automatic denied;
        if (op !== 0) $fatal(1,"unexpected request");
        tick();
        if ({fault,done,op} !== 4'b1000) $fatal(1,"missing fault");
    endtask
    task automatic finish_job;
        repeat(3) begin
            if (op !== target || done || fault) $fatal(1,"request lost");
            tick();
        end
        ack=1; tick(); ack=0;
        if (op !== 0 || done) $fatal(1,"premature completion");
        tick();
        if (!done || retired !== target) $fatal(1,"readback");
        tick(); if (done || ready) $fatal(1,"repeat");
    endtask
    task automatic check_reader;
        rst_n=0; isolated=0; grant=0; run=1; repeat(4) tick();
        if ({trust,reader_fault,allow_b,allow_a} !== {2'b10,~target})
            $fatal(1,"runtime authorization");
        run=0; isolated=1; grant=1; tick();
    endtask
    initial begin
        grant=0; launch(1); denied(); grant=1;
        sealed=0; launch(0); denied(); sealed=1;
        lifecycle=1; launch(0); denied(); lifecycle=2;
        policy=0; launch(0); denied(); policy=1;
        target=3; launch(0); denied(); target=0; launch(0); denied(); target=1;
        signer=7; launch(0); denied(); signer=11;
        recovery=7; launch(0); denied(); recovery=11;
        release_ok=0; launch(0); denied(); release_ok=1;
        recovery_ok=0; launch(0); denied(); recovery_ok=1;
        version=2; launch(0); denied(); version=4;
        fallback=3; launch(0); denied(); fallback=4;
        launch(0); tick(); isolated=0; #1; denied(); isolated=1;
        launch(0); denied(); // warm reset cannot retry a possibly issued pulse
        launch(1); tick(); fallback=5; #1; denied(); fallback=4;
        launch(1); tick(); primary=9; #1; denied(); primary=7;
        launch(1); tick(); err=1; #1; denied(); err=0;
        launch(1); drop=1; ack=1; tick(); ack=0; drop=0; denied();
        launch(0); denied();
        launch(1); finish_job(); check_reader();
        // A cold reset cannot authorize retiring the remaining signer.
        target=2; signer=7; recovery=7; launch(1); denied();
        // New part. A durable write with a lost reply survives an abort.
        retired=0; launch(1); lost=1; tick(); lost=0;
        abort_req=1; tick(); abort_req=0;
        if (done || |op || retired !== 2) $fatal(1,"lost acknowledgement");
        launch(0); denied(); check_reader();
        retired=0; launch(1); finish_job(); check_reader();
        $display("PASS: signer retirement, recovery eligibility, interruption and runtime handoff");
        $finish;
    end
    initial #10000 $fatal(1,"timeout");
endmodule
`default_nettype wire
