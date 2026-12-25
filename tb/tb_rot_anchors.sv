// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns/1ps
module tb_rot_anchors;
    logic clk=0, cold_n=0, rst_n=0, abort_req=0;
    logic sensed=1, err=0, sealed=1, start=0, verdict=0, health=0, commit_req=0;
    logic [255:0] primary=1, backup=2, signer=1, recovery_signer=2;
    logic [1:0] revoked=0;
    logic [31:0] id=0;
    wire req, trust, fault, allowed, recovery_allowed;
    wire ready, verifying, app, rom, confirmed, selector_we;
    wire [1:0] bank_we;
    wire [3:0] failure;
    localparam logic [33:0] Record = {2'd2,32'd3};
    always #5 clk=!clk;
    quarc_rot_anchors roots (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(rst_n), .abort_i(abort_req),
        .sense_req_o(req), .sense_valid_i(sensed), .sense_error_i(err),
        .sealed_i(sealed), .primary_i(primary), .backup_i(backup), .revoked_i(revoked),
        .signer_i(signer), .recovery_signer_i(recovery_signer),
        .trust_valid_o(trust), .fault_o(fault), .key_allowed_o(allowed),
        .recovery_key_allowed_o(recovery_allowed)
    );
    // All non-key verifier and recovery checks are positive in this fixture.
    quarc_rot_v1 dut (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(rst_n), .abort_i(abort_req),
        .storage_valid_i(1'b1), .storage_error_i(1'b0), .program_ack_i(1'b0),
        .bank0_i({~Record,Record}), .bank1_i(68'b0), .selector_i(2'b10),
        .bank_we_o(bank_we), .selector_we_o(selector_we),
        .trust_valid_i(trust), .key_allowed_i(allowed), .recovery_ok_i(recovery_allowed),
        .pmp_locked_i(1'b1), .ram_locked_i(1'b1), .wipe_done_i(1'b0),
        .start_i(start), .attempt_i(id), .source_i(2'b0), .image_i(256'd17),
        .verdict_valid_i(verdict), .verdict_attempt_i(id), .verdict_source_i(2'b0),
        .verdict_image_i(256'd17), .signature_ok_i(1'b1), .version_i(32'd3),
        .health_valid_i(health), .health_ok_i(1'b1), .health_attempt_i(id),
        .commit_i(commit_req), .commit_attempt_i(id), .recovery_version_i(32'd3),
        .start_ready_o(ready), .verify_ready_o(verifying), .app_enable_o(app),
        .rom_enable_o(rom), .confirmed_o(confirmed), .failure_o(failure)
    );
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic restart(input logic ok);
        rst_n=0; tick(); rst_n=1; sensed=1; repeat(3) tick();
        if ({req,trust,app,rom} !== 0) $fatal(1,"stale sense");
        sensed=0; repeat(3) tick();
        if (!req || trust || rom) $fatal(1,"delayed sense");
        sensed=1; repeat(3) tick();
        if ({trust,ready,rom,fault} !== {ok,ok,ok,!ok}) $fatal(1,"sense result");
    endtask
    task automatic verify_image(input logic ok);
        id=id+1; start=1; tick(); start=0;
        if (!verifying || allowed !== ok) $fatal(1,"signer");
        verdict=1; tick(); verdict=0;
        if (app !== ok || failure !== (ok ? 0 : 6)) $fatal(1,"trial");
    endtask
    task automatic publish(input logic ok);
        health=1; tick(); health=0;
        commit_req=1; tick(); commit_req=0; repeat(2) tick();
        if (confirmed !== ok || failure !== (ok ? 0 : 8)) $fatal(1,"recovery");
    endtask
    always @(posedge clk) if (cold_n) begin
        if (!trust && {rom,app,allowed,recovery_allowed} !== 0) $fatal(1,"trust loss");
        if (|bank_we || selector_we) $fatal(1,"unexpected storage write");
    end
    initial begin
        tick(); cold_n=1;
        sealed=0; restart(0); sealed=1;
        primary=0; restart(0); primary=1;
        backup='1; restart(0); backup=1; restart(0); backup=2;
        signer=3; restart(1); verify_image(0);
        signer=1; restart(1); verify_image(1); publish(1);
        revoked=1; #1;
        if (app || trust || !fault) $fatal(1,"live retirement");
        tick(); if (failure !== 3) $fatal(1,"lost authority");
        revoked=0; restart(0);
        revoked=1; restart(1); verify_image(0);
        signer=2; recovery_signer=1; restart(1); verify_image(1); publish(0);
        recovery_signer=2; restart(1); verify_image(1); publish(1);
        sensed=0; tick(); sensed=1; tick();
        if (!fault || app) $fatal(1,"dropped sense");
        backup=3; restart(0); backup=2;
        restart(1); err=1; tick(); err=0; tick();
        if (!fault || trust) $fatal(1,"latched sense error");
        abort_req=1; tick(); abort_req=0; sensed=0; tick(); sensed=1; tick();
        if (!trust || !allowed) $fatal(1,"abort recovery");
        revoked=3; tick(); revoked=1; restart(0);
        $display("PASS: anchor sensing, revocation, recovery signer and RoT execution gates");
        $finish;
    end
    initial #10000 $fatal(1,"timeout");
endmodule
`default_nettype wire
