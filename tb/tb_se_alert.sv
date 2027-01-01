// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_se_alert;
    logic rma=0, clk=0, por_n=0, authorized=1, eligible=1, owner_valid=1;
    logic platform_fault=0, entropy_fault=0, signer_fault=0;
    logic [5:0] clean=0;
    wire hold, grant, cleanup_done, fatal, escalated;
    logic storage_ack=0, storage_fault=0, retire_allowed=0;
    wire storage_req, storage_retire, pending_hold, access, complete, alarm, timeout_hit;
    quarc_se_alert #(.TimeoutBits(3), .HasStorage(0)) dut (
        .storage_req(), .storage_retire(), .ram_clean(clean[5]), .clean(clean[4:0]), .*);
    quarc_se_alert #(.TimeoutBits(5)) backed (
        .ram_clean(clean[5]), .clean(clean[4:0]), .hold(pending_hold), .grant(access),
        .cleanup_done(complete), .fatal(alarm), .escalated(timeout_hit), .*);
    always #20 clk=!clk;
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic boot;
        por_n=0; tick();
        clean='1; por_n=1; tick();
        if (grant || cleanup_done) $fatal(1,"single clean sample");
        tick();
        if (!cleanup_done || grant) $fatal(1,"boot scrub");
        tick();
        if (hold || grant || cleanup_done) $fatal(1,"boot release");
        tick();
        if (!grant || fatal || cleanup_done) $fatal(1,"startup grant");
    endtask
    initial begin
        // Every missing acknowledgement blocks release, even if five
        // others stay asserted. Late completion cannot undo escalation.
        for (int i=0;i<6;i++) begin
            boot();
            clean[i]=0; eligible=0; #1;
            if (grant) $fatal(1,"late revoke");
            tick(); eligible=1;
            repeat (7) begin
                tick();
                if (grant || cleanup_done || escalated) $fatal(1,"early release");
            end
            tick();
            if (!fatal || !escalated) $fatal(1,"deadline");
            clean='1; authorized=0; tick(); authorized=1; tick();
            if (!escalated || grant || cleanup_done) $fatal(1,"late ack");
        end
        boot();
        authorized=0; clean=0; tick();
        authorized=1; clean='1; tick(); clean=0; tick();
        if (grant || cleanup_done) $fatal(1,"glitch");
        clean='1; repeat (12) tick();
        if (grant || fatal || !cleanup_done) $fatal(1,"stale owner");
        authorized=0; tick(); authorized=1; tick();
        if (!grant || fatal) $fatal(1,"fresh restart");
        for (int i=0;i<3;i++) begin
            boot();
            platform_fault=i==0; entropy_fault=i==1; signer_fault=i==2; #1;
            if (!fatal || (i!=2 && grant)) $fatal(1,"fault isolation");
            tick();
            platform_fault=0; entropy_fault=0; signer_fault=0;
            authorized=0; repeat (4) tick(); authorized=1; tick();
            if (!fatal || grant || escalated || !cleanup_done) $fatal(1,"fatal reopened");
        end
        // Released but not yet authorized: a fault, RMA or a client that
        // becomes dirty must hold the processor again.
        for (int i=0;i<3;i++) begin
            authorized=0; por_n=0; tick();
            clean='1; por_n=1; repeat (3) tick();
            if (hold || grant || fatal) $fatal(1,"ready without a request");
            platform_fault=i==0; rma=i==1; if (i==2) clean[3]=0;
            tick();
            if (!hold || grant || fatal !== (i==0)) $fatal(1,"ready state ignored event %0d",i);
            platform_fault=0; clean='1; repeat (6) tick();
            if (hold !== (i!=2)) $fatal(1,"wrong release after event %0d",i);
            rma=0;
        end
        authorized=1;
        boot();
        rma=1; #1;
        if (grant) $fatal(1,"RMA grant");
        authorized=0; repeat (8) tick();
        if (!hold || !cleanup_done || fatal) $fatal(1,"RMA release");
        // An acknowledgement left high across reset cannot count.
        rma=0; authorized=1; storage_ack=1;
        boot();
        if (storage_req || complete || access) $fatal(1,"stale backend ack");
        storage_ack=0; tick();
        if (!storage_req || storage_retire) $fatal(1,"ordinary cleanup");
        storage_ack=1; tick(); storage_ack=0; tick();
        if (!storage_req || complete) $fatal(1,"short ack");
        storage_ack=1; repeat (4) tick();
        if (storage_req || complete || !pending_hold) $fatal(1,"ack not released");
        storage_ack=0; repeat (5) tick();
        if (!access || pending_hold) $fatal(1,"backend blocked boot");
        authorized=0; repeat (2) tick();
        if (!storage_req || storage_retire) $fatal(1,"revocation scope");
        storage_ack=1; tick();
        rma=1; repeat (3) tick();
        if (storage_req || storage_retire || complete) $fatal(1,"unverified RMA");
        retire_allowed=1; repeat (2) tick();
        if (storage_req || complete) $fatal(1,"reused ordinary ack");
        storage_ack=0; tick();
        if (!storage_req || !storage_retire) $fatal(1,"missing retirement");
        storage_ack=1; repeat (2) tick(); storage_ack=0; repeat (4) tick();
        if (!complete || !pending_hold || access || alarm) $fatal(1,"retirement");
        rma=0; authorized=1; boot();
        repeat (32) tick();
        storage_ack=1; repeat (3) tick();
        if (!alarm || !timeout_hit || storage_req || complete || access)
            $fatal(1,"late storage completion");
        $display("PASS SE alert isolation, cleanup deadlines, fresh storage ack and RMA scope");
        $finish;
    end
endmodule
`default_nettype wire
