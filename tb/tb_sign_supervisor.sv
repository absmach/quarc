// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_sign_supervisor;
    logic clk=0, rst_n=0, grant_i=0, policy_valid_i=1, policy_fault_i=0;
    logic lifecycle_fault_i=0, boot_confirmed_i=1, transition_i=0;
    logic [1:0] policy_state_i=2, lifecycle_i=2;
    logic [31:0] owner_i=7, raw_word=0;
    logic [255:0] anchor_i, challenge_i;
    logic [127:0] payload_i;
    logic start_i=0, valid_i=0, last_i=0, accept_i=0, raw_valid=1, raw_fail=0;
    logic [7:0] byte_i;
    wire ready_o, accept_o, valid_o, last_o, done_o, fault_o, wiped_o, raw_ready;
    wire [7:0] byte_o;
    logic [7:0] fixture [0:5292];
    integer fd, cycles=0, starts=0, count=0;
    quarc_sign_supervisor #(.DeadlineBits(24)) dut (.*);
    always #5 clk=!clk;
    always @(posedge clk) begin
        cycles <= cycles+1;
        if (cycles>40000000) $fatal(1,"timeout %d %d",dut.state,dut.service.phase);
        if (raw_valid && raw_ready) raw_word <= raw_word+1;
        if (dut.service.generate_start) starts <= starts+1;
        if (dut.auth_use && (dut.service.generate_start || dut.service.sign_start))
            $fatal(1,"verifier overlap");
        if (!valid_o && (last_o || byte_o!==0)) $fatal(1,"output leak");
        if (done_o && dut.state!=dut.Done) $fatal(1,"early completion");
        if (valid_o && (!grant_i || fault_o || !boot_confirmed_i)) $fatal(1,"unauthorized output");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic arm;
        grant_i=0; valid_i=0; start_i=0; last_i=0; accept_i=0; owner_i=7;
        tick();
        while (!wiped_o) tick();
        for (int n=0;n<32;n++) begin
            anchor_i[255-8*n-:8]=fixture[n];
            challenge_i[255-8*n-:8]=n[7:0];
        end
        for (int n=0;n<16;n++) payload_i[127-8*n-:8]=n[7:0];
        grant_i=1;
        tick();
        if (!ready_o) $fatal(1,"not armed");
    endtask
    task automatic send(input int length, input bit corrupt);
        start_i=1; tick(); start_i=0;
        payload_i=~payload_i; // A late host rewrite must have no effect.
        for (int n=0;n<length;n++) begin
            byte_i=fixture[n+32] ^ {7'd0,corrupt && n==1952};
            last_i=n==length-1;
            valid_i=1;
            while (!accept_o && !fault_o) tick();
            if (fault_o) $fatal(1,"unexpected denial at %d",n);
            tick();
            if (n%127==0) begin valid_i=0; tick(); end
        end
        valid_i=0; last_i=0;
    endtask
    task automatic denied;
        while (!fault_o && !valid_o && !done_o) tick();
        if (!fault_o || starts || raw_word || valid_o) $fatal(1,"accepted invalid request");
        repeat (3) tick();
        if (ready_o || !fault_o) $fatal(1,"rearmed without revocation");
    endtask
    initial begin
        fd=$fopen("build/supervisor-request.bin","rb");
        if (!fd || $fread(fixture,fd)!=5293) $fatal(1,"fixture");
        $fclose(fd);
        repeat (3) tick();
        anchor_i=1; challenge_i=1;
        grant_i=1; rst_n=1; repeat (5400) tick();
        if (ready_o) $fatal(1,"reset rearmed stale grant");
        arm(); anchor_i=0; tick(); if (ready_o) $fatal(1,"empty anchor");
        arm(); owner_i=0; tick(); if (ready_o) $fatal(1,"empty owner");
        arm(); challenge_i=0; tick(); if (ready_o) $fatal(1,"empty challenge");
        arm(); policy_state_i=1; tick(); if (ready_o) $fatal(1,"unlocked"); policy_state_i=2;
        arm(); send(4,0); denied();
        arm(); start_i=1; tick(); start_i=0;
        while (!accept_o) tick();
        denied();
        if (!dut.timeout) $fatal(1,"stalled proof did not expire");
        arm(); send(5261,1); denied();
        arm(); anchor_i[3]=~anchor_i[3]; send(5261,0); denied();
        arm(); challenge_i[0]=~challenge_i[0]; send(5261,0); denied();
        arm(); payload_i[1]=~payload_i[1]; send(5261,0); denied();
        arm(); send(5261,0); owner_i=9; tick(); denied();
        $display("PASS request framing, trust, proof, challenge, message and owner binding");
        arm(); send(5261,0);
        fd=$fopen("build/supervisor-response.bin","wb");
        if (!fd) $fatal(1,"file");
        while (count<5261) begin
            while (!valid_o && !fault_o) tick();
            if (fault_o || last_o !== (count==5260)) $fatal(1,"response %d",count);
            if (count%97==0) begin
                byte_i=byte_o; repeat (3) tick();
                if (!valid_o || byte_o!==byte_i) $fatal(1,"stall");
            end
            $fwrite(fd,"%c",byte_o);
            accept_i=1; tick(); accept_i=0; count++;
        end
        $fclose(fd);
        while (!done_o && !fault_o) tick();
        if (fault_o || !wiped_o || starts!=1 || dut.service.key_valid) $fatal(1,"cleanup");
        start_i=1; repeat (5) tick();
        if (!done_o || ready_o || starts!=1) $fatal(1,"replay");
        $display("PASS one-shot signing, stalls, wipe and held-grant replay denial");
        // Reuse the test vector only to reach the output-stall state.
        // Real platforms retire the challenge on every grant.
        arm(); send(5261,0);
        while (!valid_o && !fault_o) tick();
        if (fault_o || !dut.service.key_valid) $fatal(1,"no live key");
        transition_i=1;
        #1;
        if (valid_o || byte_o!==0 || !fault_o || dut.service.key_valid)
            $fatal(1,"release during lifecycle transition");
        tick(); transition_i=0;
        while (!wiped_o) tick();
        if (!fault_o || valid_o || ready_o || starts!=2)
            $fatal(1,"lost revocation");
        for (int n=0;n<4032;n++)
            if (dut.service.signer.slot.sk[n]!==0) $fatal(1,"stale slot");
        $display("PASS stalled output revocation and key erasure");
        $finish;
    end
endmodule
`default_nettype wire
