// SPDX-License-Identifier: Apache-2.0
// Standalone integration example. Only this fixture supplies mock trust inputs.
`default_nettype none
`timescale 1ns/1ps
module tb_quarc_rot;
    logic clk=0, cold_n=0, rst_n=0, abort_req=0;
    logic sensed=1, io_error=0, ack=0;
    logic [67:0] bank0, bank1;
    logic [1:0] selector;
    wire [1:0] bank_we, selector_data, lc;
    wire selector_we;
    wire [67:0] bank_data;
    logic anchors=1, pmp=1, locked=1, wiped=0;
    wire wipe, debug_en, rom, app, ready, verifying, trial, healthy, confirmed;
    logic start=0, verdict=0, signed_ok=1, key_ok=1;
    logic [31:0] id=0, reply_id, version=5;
    logic [31:0] health_id, commit_id;
    logic [1:0] source, reply_source;
    logic [255:0] digest=256'h1234, reply_digest;
    logic health=0, good=1, commit_req=0, recovery_ok=1;
    logic [31:0] recovery_version=5;
    wire [31:0] minimum;
    wire [3:0] reason;
    quarc_rot_v1 dut (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(rst_n), .abort_i(abort_req),
        .storage_valid_i(sensed), .storage_error_i(io_error), .program_ack_i(ack),
        .bank0_i(bank0), .bank1_i(bank1), .selector_i(selector),
        .bank_we_o(bank_we), .bank_data_o(bank_data),
        .selector_we_o(selector_we), .selector_data_o(selector_data),
        .trust_valid_i(anchors), .pmp_locked_i(pmp), .ram_locked_i(locked),
        .wipe_done_i(wiped), .wipe_req_o(wipe), .debug_enable_o(debug_en),
        .rom_enable_o(rom), .app_enable_o(app), .start_ready_o(ready),
        .verify_ready_o(verifying), .trial_o(trial), .healthy_o(healthy),
        .confirmed_o(confirmed), .start_i(start), .attempt_i(id),
        .source_i(source), .image_i(digest), .verdict_valid_i(verdict),
        .signature_ok_i(signed_ok), .key_allowed_i(key_ok),
        .verdict_attempt_i(reply_id), .verdict_source_i(reply_source),
        .verdict_image_i(reply_digest), .version_i(version),
        .health_valid_i(health), .health_ok_i(good), .health_attempt_i(health_id),
        .commit_i(commit_req), .commit_attempt_i(commit_id), .recovery_ok_i(recovery_ok),
        .recovery_version_i(recovery_version), .lifecycle_o(lc),
        .floor_o(minimum), .failure_o(reason)
    );

    always #5 clk = !clk;
    integer writes=0;
    logic drop_write=0;
    always @(posedge clk) begin
        if (ack && !drop_write) begin
            if (bank_we[0]) bank0 <= bank_data;
            if (bank_we[1]) bank1 <= bank_data;
            if (selector_we) selector <= selector_data;
            if (|bank_we) writes <= writes+1;
        end
        assert(debug_en === 0) else $fatal(1,"FAIL: authorization invariant");
        assert(!(rom && app)) else $fatal(1,"FAIL: authorization invariant");
        if (app) assert(cold_n && rst_n && !abort_req && sensed && !io_error &&
                        lc == 2 && locked && pmp && anchors && !reason) else $fatal(1,"FAIL: authorization invariant");
        if (!cold_n || !rst_n || abort_req || io_error)
            assert({app,rom,bank_we,selector_we} === 0) else $fatal(1,"FAIL: authorization invariant");
        if (selector_we || |bank_we) assert(!app && !rom && !confirmed) else $fatal(1,"FAIL: authorization invariant");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic reset_run;
        rst_n=0; tick(); rst_n=1; repeat(4) tick();
    endtask
    task automatic launch(input logic [1:0] src);
        if (!ready || !rom || app) $fatal(1,"FAIL: ROM gate");
        source=src; id=id+1; start=1; tick(); start=0;
        if (!verifying || app) $fatal(1,"FAIL: verify gate");
        reply_id=id; health_id=id; commit_id=id; reply_source=src; reply_digest=digest;
    endtask
    task automatic respond;
        verdict=1; tick(); verdict=0;
    endtask
    task automatic expect_fail(input logic [3:0] code);
        if (reason !== code || app !== 0 || debug_en !== 0 || rom !== 0)
            $fatal(1,"FAIL: expected %d got %d",code,reason);
    endtask
    task automatic approve;
        launch(0); respond();
        if (!trial || !app || confirmed) $fatal(1,"FAIL: trial");
        health=1; tick(); health=0;
        if (!healthy || !app || confirmed) $fatal(1,"FAIL: health");
        commit_req=1; tick(); commit_req=0;
    endtask
    task automatic write_bank;
        repeat(3) begin
            if (bank_we != 2 || selector_we || confirmed) $fatal(1,"FAIL: bank wait");
            tick();
        end
        ack=1; tick(); ack=0; tick();
    endtask
    task automatic publish_record;
        repeat(3) begin
            if (!selector_we || bank_we || confirmed) $fatal(1,"FAIL: selector wait");
            tick();
        end
        ack=1; tick(); ack=0;
    endtask
    // Capture requests and permissions together just before each rising edge.
    // The test drives inputs on falling edges, so no simulator race is needed.
    integer trace_file=0, cycle=0;
    string trace_path;
    always @(posedge clk) if (trace_file != 0) begin
        $fdisplay(trace_file,"%0d,%0d,%0d,%b,%b,%b,%b,%b,%b,%b,%b,%b,%b,%b,%b,%b,%b,%b,%08x,%0d",
            cycle,id,source,start,abort_req,verdict,health,commit_req,ack,bank_we,
            selector_we,selector,rom,verifying,trial,healthy,confirmed,app,minimum,reason);
        cycle=cycle+1;
    end
    task automatic handoff;
        // A fresh epoch, with a retained Locked record at version 6.
        cold_n=0; id=0; tick();
`ifndef ROT_MAPPED
        if (dut.u_rollback.counter !== 1) $fatal(1,"FAIL: rollback cold reset");
`endif
        if (lc !== 0 || app || rom)
            $fatal(1,"FAIL: cold reset of policy shadows");
        cold_n=1; repeat(4) tick();
        if (lc !== 2 || minimum !== 6) $fatal(1,"FAIL: protected restore");
        if ($value$plusargs("trace=%s",trace_path)) begin
            trace_file=$fopen(trace_path,"w");
            if (!trace_file) $fatal(1,"FAIL: unable to open trace");
            $fdisplay(trace_file,"cycle,id,source,start,abort,verdict,health,commit,ack,bank_we,selector_we,selector,rom,verify_ready,trial,healthy,confirmed,app,floor_hex,failure");
        end
        version=7; recovery_version=7;
        launch(0);
        repeat(3) begin
            if (app || !verifying) $fatal(1,"FAIL: missing verifier reply");
            tick();
        end
        abort_req=1; tick(); abort_req=0; repeat(4) tick();
        launch(1); respond();
        if (!trial || !app) $fatal(1,"FAIL: recovery trial");
        health=1; tick(); health=0;
        if (!healthy || confirmed) $fatal(1,"FAIL: premature commit");
        commit_req=1; tick(); commit_req=0;
        // The authorized values must be captured even as the input bus changes.
        version=99; reply_id=0;
        write_bank(); publish_record();
        if (confirmed || app) $fatal(1,"FAIL: missing readback barrier");
        repeat(2) tick();
        if (!confirmed || !app || minimum !== 7) $fatal(1,"FAIL: recovery release");
        tick();
        if (trace_file) begin
            $fclose(trace_file);
            trace_file=0;
        end
    endtask
    localparam logic [33:0] Initial = {2'd2,32'd3};
    initial begin
        bank0=0; bank1=0; selector=0;
        tick(); cold_n=1; reset_run(); expect_fail(1);
        selector=2'b10; bank0={~Initial,Initial} ^ 68'd1;
        reset_run(); expect_fail(1);
        bank0={~34'd3,34'd3}; reset_run(); expect_fail(2);
        bank0={~Initial,Initial}; sensed=0; reset_run();
        if (rom || app || ready) $fatal(1,"FAIL: missing storage");
        sensed=1; anchors=0; repeat(5) tick();
        if (rom || app || ready) $fatal(1,"FAIL: missing anchors");
        anchors=1; pmp=0; tick();
        if (!rom || app || ready) $fatal(1,"FAIL: PMP setup");
        pmp=1; tick();
        launch(0); abort_req=1; tick(); abort_req=0; repeat(4) tick();
        launch(1); reply_id=id-1; respond(); expect_fail(6);
        reset_run(); launch(2); signed_ok=0; respond(); expect_fail(6); signed_ok=1;
        reset_run(); launch(0); key_ok=0; respond(); expect_fail(6); key_ok=1;
        reset_run(); launch(0); version=2; respond(); expect_fail(6); version=5;
        reset_run(); launch(0); reply_source=1; respond(); expect_fail(6);
        reset_run(); launch(0); reply_digest=0; respond(); expect_fail(6);
        reset_run(); start=1; tick(); start=0; expect_fail(5);
        reset_run(); launch(1); respond();
        if (!trial || !app) $fatal(1,"FAIL: authenticated recovery");
        locked=0; tick(); expect_fail(4); locked=1;
        reset_run(); launch(0); respond(); health=1; good=0; tick();
        health=0; good=1; expect_fail(7);
        reset_run(); launch(0); respond(); commit_req=1; tick();
        commit_req=0; expect_fail(8);
        reset_run(); recovery_version=4; approve(); expect_fail(8); recovery_version=5;
        reset_run(); approve(); io_error=1; tick(); expect_fail(1); io_error=0;
        reset_run(); approve(); drop_write=1; write_bank(); drop_write=0;
        tick(); expect_fail(1);
        reset_run(); approve(); write_bank(); reset_run();
        if (minimum !== 3) $fatal(1,"FAIL: premature publication");
        approve(); write_bank(); publish_record(); reset_run();
        if (minimum !== 5) $fatal(1,"FAIL: lost publication");
        version=4; launch(1); respond(); expect_fail(6);
        reset_run(); version=5; approve(); tick();
        if (!confirmed || !app || writes != 2) $fatal(1,"FAIL: same-version commit");
        // Upgrade in the other direction with no reset during completion.
        reset_run(); version=6; recovery_version=6; approve();
        if (bank_we !== 1) $fatal(1,"FAIL: bank selection");
        ack=1; tick(); ack=0; tick(); publish_record(); repeat(2) tick();
        if (!confirmed || !app || minimum !== 6) $fatal(1,"FAIL: confirmation");
        reset_run();
        if (minimum !== 6 || confirmed || app) $fatal(1,"FAIL: warm restart");
        reset_run(); launch(0); respond();
        health_id=id-1; health=1; tick(); health=0; expect_fail(7);
        reset_run(); launch(0); respond(); health=1; tick(); health=0;
        commit_id=id-1; commit_req=1; tick(); commit_req=0; expect_fail(8);
        reset_run(); ack=1; tick(); ack=0; expect_fail(1);
        // Keep a bank write pending, then abandon it. An old reply outside
        // the transaction must not release a new attempt.
        reset_run(); version=7; recovery_version=7; approve();
        repeat(4) tick();
        if (bank_we !== 2 || app || confirmed) $fatal(1,"FAIL: missing storage reply");
        abort_req=1; tick(); abort_req=0; sensed=0; tick();
        ack=1; tick(); ack=0; expect_fail(1); sensed=1;
        reset_run();
        if (minimum !== 6) $fatal(1,"FAIL: abandoned write published");
        // An acknowledgement held into the readback cycle is also invalid.
        approve(); ack=1; tick(); tick(); ack=0; expect_fail(1);
        reset_run(); approve(); write_bank();
        anchors=0; ack=1; tick(); ack=0; anchors=1;
        if (selector !== 2'b10 || !reason) $fatal(1,"FAIL: trust loss during commit");
        reset_run(); handoff();
        // The adapter committed the selector but lost the reply. Mirror its
        // new value only after quiescing and sensing the storage again.
        reset_run(); version=8; recovery_version=8; approve();
        if (bank_we !== 1) $fatal(1,"FAIL: retry bank");
        ack=1; tick(); ack=0; tick();
        if (!selector_we || selector_data !== 2'b10) $fatal(1,"FAIL: retry selector");
        repeat(3) tick();
        abort_req=1; sensed=0; tick(); abort_req=0; tick();
        selector=2'b10; sensed=1; repeat(4) tick();
        if (!ready || minimum !== 8 || app || confirmed)
            $fatal(1,"FAIL: lost selector response recovery");
        version=7; launch(2); respond(); expect_fail(6);
        bank0={~34'h3_0000_0008,34'h3_0000_0008}; reset_run(); expect_fail(2);
        if (!wipe || debug_en) $fatal(1,"FAIL: RMA");
        // RMA persists in the selected bank. A pre-existing wipe reply is stale.
        wiped=1; cold_n=0; tick(); cold_n=1; repeat(6) tick();
        expect_fail(2);
        if (!wipe || ready || lc!=3) $fatal(1,"FAIL: stale RMA acknowledgement");
        wiped=0; tick(); wiped=1; tick();
        expect_fail(2);
        if (wipe || ready || |bank_we || selector_we) $fatal(1,"FAIL: RMA isolation");
        reset_run(); expect_fail(2);
        if (!wipe) $fatal(1,"FAIL: warm restart needs fresh wipe");
        wiped=0;
`ifdef ROT_MAPPED
        // Exercise every physical Q output while the application is authorized.
`define CHECK_STATE_BIT(N, WRONG) \
        cold_n=0; tick(); cold_n=1; repeat(4) tick(); \
        launch(0); respond(); \
        if (app !== 1 || lc !== 2) $fatal(1,"FAIL: mapped trial"); \
        force dut.\u_lifecycle.code[N] = WRONG; \
        #1; \
        if ({app,rom,wipe} !== 3'b001) $fatal(1,"FAIL: lifecycle bit %d",N); \
        tick(); release dut.\u_lifecycle.code[N] ; \
        tick(); if (app || rom || !wipe) $fatal(1,"FAIL: lost fault");
        bank0={~Initial,Initial}; selector=2'b10; version=5;
        `CHECK_STATE_BIT(0,0)
        `CHECK_STATE_BIT(1,1)
        `CHECK_STATE_BIT(2,0)
        `CHECK_STATE_BIT(3,1)
        `CHECK_STATE_BIT(4,0)
        `CHECK_STATE_BIT(5,1)
        `CHECK_STATE_BIT(6,0)
        `CHECK_STATE_BIT(7,1)
`undef CHECK_STATE_BIT
        $display("PASS: eight mapped lifecycle fault checks");
`endif
        $display("PASS: RoT isolation, retries, rejection, health, storage delays and reset");
        $finish;
    end
    initial #10000 $fatal(1,"TIMEOUT");
endmodule
`default_nettype wire
