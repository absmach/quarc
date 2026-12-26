// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns/1ps
module tb_rot_storage;
    logic clk=0, cold_n=0, rst_n=0, abort_req=0;
    logic [2:0] request=0;
    logic [1:0] lc=0, retired=0;
    logic isolated=1, start=0, sensed=0, ack=0, sealed=0;
    logic [255:0] primary=0, backup=0, signer=7;
    wire [4:0] op;
    wire [255:0] data_out;
    wire req, ready, done, fault, trust, allowed, recovery_allowed;
    always #5 clk=!clk;
    quarc_rot_storage storage (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(rst_n), .abort_i(abort_req),
        .request_i(request), .isolated_i(isolated), .factory_grant_i(1'b1),
        .prerequisites_ok_i(1'b1), .retire_grant_i(1'b1), .start_i(start),
        .new_primary_i(256'd7), .new_backup_i(256'd11), .retire_i(2'd1),
        .policy_valid_i(1'b1), .lifecycle_i(lc), .floor_i(32'd3),
        .release_ok_i(1'b1), .recovery_ok_i(1'b1), .signer_i(signer),
        .recovery_signer_i(256'd11), .release_version_i(32'd3), .recovery_version_i(32'd3),
        .sense_req_o(req), .sense_valid_i(sensed), .sense_error_i(1'b0),
        .sealed_i(sealed), .primary_i(primary), .backup_i(backup), .revoked_i(retired),
        .program_ack_i(ack), .program_o(op), .data_o(data_out),
        .ready_o(ready), .done_o(done), .fault_o(fault), .trust_valid_o(trust),
        .key_allowed_o(allowed), .recovery_key_allowed_o(recovery_allowed)
    );

    logic boot=0, verdict=0;
    logic [31:0] id=0;
    wire app, rom, boot_ready;
    wire [3:0] failure;
    wire [33:0] record = {lc,32'd3};
    quarc_rot_v1 policy (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(rst_n), .abort_i(abort_req),
        .storage_valid_i(1'b1), .storage_error_i(1'b0), .program_ack_i(1'b0),
        .bank0_i({~record,record}), .bank1_i(68'b0), .selector_i(2'b10),
        .trust_valid_i(trust), .key_allowed_i(allowed), .recovery_ok_i(recovery_allowed),
        .pmp_locked_i(1'b1), .ram_locked_i(1'b1), .wipe_done_i(1'b0),
        .start_i(boot), .attempt_i(id), .source_i(2'b0), .image_i(256'd17),
        .verdict_valid_i(verdict), .verdict_attempt_i(id), .verdict_source_i(2'b0),
        .verdict_image_i(256'd17), .signature_ok_i(1'b1), .version_i(32'd3),
        .health_valid_i(1'b0), .health_ok_i(1'b0), .health_attempt_i(id),
        .commit_i(1'b0), .commit_attempt_i(id), .recovery_version_i(32'd3),
        .start_ready_o(boot_ready), .app_enable_o(app), .rom_enable_o(rom), .failure_o(failure)
    );

    always @(posedge clk) begin
        if ((!trust || request != 1) && {app,rom} !== 0) $fatal(1,"execution isolation");
        if (|op && (!req || app || rom || trust || !isolated)) $fatal(1,"write isolation");
        if (ack) case (op)
            1: primary <= primary | data_out;
            2: backup <= backup | data_out;
            4: sealed <= 1;
            8: retired <= retired | 1;
            0: ; // injected stray acknowledgement
            default: $fatal(1,"unexpected operation");
        endcase
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic session(input logic [2:0] mode);
        abort_req=1; tick(); request=mode; abort_req=0;
        sensed=1; repeat(2) tick();
        if (req || trust || ready || |op) $fatal(1,"stale reply");
        sensed=0; repeat(3) tick();
        if (req !== 1) $fatal(1,"session %d",mode);
        sensed=1; repeat(3) tick();
    endtask
    task automatic submit;
        if (!ready) $fatal(1,"not ready");
        start=1; tick(); start=0; #1;
    endtask
    task automatic write_field(input logic [4:0] expected);
        repeat(2) begin
            if (op !== expected) $fatal(1,"write %d missing",expected);
            tick();
        end
        ack=1; tick(); ack=0; tick();
    endtask
    task automatic execute(input logic ok);
        if (!boot_ready || !trust || allowed !== ok) $fatal(1,"runtime identity");
        id=id+1; boot=1; tick(); boot=0;
        verdict=1; tick(); verdict=0;
        if (app !== ok || failure !== (ok ? 0 : 6)) $fatal(1,"execution gate");
    endtask
    task automatic denied;
        tick();
        if ({fault,trust,op,ready,done} !== {1'b1,8'b0}) $fatal(1,"missing fault");
    endtask
    initial begin
        tick(); cold_n=1; rst_n=1; request=3; repeat(3) tick(); denied();
        session(2); submit(); write_field(1);
        request=1; denied(); // cannot redirect the pending backup write
        session(2); submit(); write_field(2); write_field(4);
        if (!sealed || !done) $fatal(1,"provisioning");
        // Trusted lifecycle transition is external to this fixture.
        lc=2; isolated=0;
        // The seal must pin both identities before the first runtime read.
        // Substitute only the unused key while presenting the correct signer.
        backup=13; session(1); denied();
        backup=11; session(1); execute(1);
        request=4; denied();
        isolated=1; signer=11; session(4); submit();
        isolated=0; denied();
        // Change the key being retired while the surviving signer still
        // matches. Suppress the pulse even on the acknowledgement edge.
        isolated=1; session(4); submit();
        primary=9; ack=1; #1;
        if (op !== 0 || !fault) $fatal(1,"changed identity reached adapter");
        denied(); ack=0; primary=7;
        if (retired !== 0) $fatal(1,"unexpected retirement");
        session(4); submit(); write_field(8);
        if (!done || retired !== 1) $fatal(1,"retirement");
        isolated=0; signer=7; session(1); execute(0);
        signer=11; session(1); execute(1);
        ack=1; denied(); ack=0;
        // Inject stale and substituted snapshots across warm sessions.
        retired=0; session(1); denied();
        retired=1; backup=13; session(1); denied();
        backup=11; session(1); execute(1);
        // Separate cold epoch. Interrupt retirement after a request edge
        // but before acknowledgement. Block a stale zero even if the
        // runtime reader never saw the new mask.
        cold_n=0; tick(); retired=0; cold_n=1; isolated=1;
        session(4); submit(); tick();
        if (op !== 8) $fatal(1,"pending retirement");
        session(1); denied();
        retired=1; session(1); execute(1);
        // A fresh epoch can accept a retirement job on the first valid
        // snapshot. An identity change during readback cannot produce done.
        cold_n=0; tick(); cold_n=1; retired=0; request=4; sensed=0;
        repeat(3) tick();
        if (!req) $fatal(1,"first sense request");
        sensed=1; #1; submit();
        if (op !== 8) $fatal(1,"first snapshot capture");
        ack=1; tick(); ack=0; primary=9; denied();
        primary=7; session(1); execute(1);
        $display("PASS: shared anchor adapter, owner isolation, signer handoff and execution gating");
        $finish;
    end
    initial #10000 $fatal(1,"timeout");
endmodule
`default_nettype wire
