// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_se_alert;
    logic rma=0, clk=0, por_n=0, authorized=1, eligible=1, owner_valid=1;
    logic platform_fault=0, entropy_fault=0, signer_fault=0;
    logic [5:0] clean=0;
    wire hold, grant, cleanup_done, fatal, escalated;
    quarc_se_alert #(.TimeoutBits(3)) dut (.ram_clean(clean[5]), .clean(clean[4:0]), .*);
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
        boot();
        rma=1; #1;
        if (grant) $fatal(1,"RMA grant");
        authorized=0; repeat (8) tick();
        if (!hold || !cleanup_done || fatal) $fatal(1,"RMA release");
        $display("PASS SE alert isolation, six cleanup deadlines, sticky faults and fresh restart");
        $finish;
    end
endmodule
`default_nettype wire
