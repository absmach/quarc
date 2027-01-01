// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_managed_sign #(parameter bit SharedXof = 0);
    logic clk=0, rst_n=0, wipe_i=0;
    logic policy_valid_i=1, policy_fault_i=0, lifecycle_fault_i=0;
    logic [1:0] lifecycle_i=2, policy_state_i=2;
    logic boot_confirmed_i=1, transition_i=0, grant_i=1;
    logic [31:0] owner_i=7;
    logic generate_grant_i=1, sign_grant_i=1;
    logic raw_valid=1, raw_fail=0;
    logic [31:0] raw_word=0;
    wire raw_ready, generate_ready, sign_ready, key_valid, fault, wiped;
    logic generate_i=0, sign_i=0;
    logic [10:0] public_addr=0;
    wire [7:0] public_byte, signature_byte;
    logic [31:0] message_bytes=16;
    logic [7:0] message_byte=0;
    logic message_valid=0, message_last=0, signature_ready=0;
    wire message_ready, signature_valid, signature_last;
    quarc_managed_sign #(.SharedXof(SharedXof)) dut (.*);
    if (SharedXof) begin : check_owner
        always @(posedge clk) if (rst_n) begin
            if (dut.shared_engine.signing_owner && dut.shared_engine.checking_owner)
                $fatal(1,"overlap");
            if (!dut.shared_engine.signing_owner && dut.sign_response !== 0)
                $fatal(1,"inactive signer");
            if (!dut.shared_engine.checking_owner && dut.verify_response !== 0)
                $fatal(1,"inactive verifier");
            if (wiped || signature_valid || dut.phase == dut.FetchPk && dut.pos == 0)
`ifdef QUARC_SIGN_LANE_XOF
                if ({dut.shared_engine.xof.sponge, dut.shared_engine.xof.columns,
                     dut.shared_engine.xof.row_start, dut.shared_engine.xof.partial} !== 0)
                    $fatal(1,"lane SHAKE residue");
`else
                if (dut.shared_engine.xof.sponge !== 0 ||
                    dut.shared_engine.xof.permutation.state_r !== 0) $fatal(1,"SHAKE residue");
`endif
        end
    end
    integer cycles=0, fd, checks=0, words=0;
    logic approved=0;
    always #5 clk=!clk;
    always @(posedge clk) begin
        cycles <= cycles+1;
        if (cycles>40000000) $fatal(1,"timeout %d",dut.phase);
        if (raw_ready && raw_valid) raw_word <= raw_word+1;
        if (dut.random_valid && dut.random_ready) words <= words+1;
        if (dut.verify_done) begin
            checks <= checks+1;
            approved <= dut.verified;
        end
        if (sign_ready || fault || !key_valid) approved <= 0;
        if (signature_valid && (!approved || !key_valid || fault)) $fatal(1,"unverified output");
        if (!signature_valid && (signature_last || signature_byte!==0)) $fatal(1,"leak");
        if ((!key_valid || fault) && public_byte!==0) $fatal(1,"key output");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic clean;
        while (!wiped) tick();
        if (key_valid || dut.random_source.instantiated || dut.random_source.drbg.key!==0)
            $fatal(1,"stale key or DRBG");
        for (integer n=0;n<4032;n++) if (dut.signer.slot.sk[n]!==0) $fatal(1,"slot");
        for (integer n=0;n<4096;n++) if (dut.message[n]!==0) $fatal(1,"message");
        for (integer n=0;n<3309;n++) if (dut.packet[n]!==0) $fatal(1,"packet");
        for (integer n=0;n<5200;n++) if (dut.verifier.packed_input[n]!==0) $fatal(1,"verify");
        for (integer n=0;n<2048;n++) if (dut.verifier.poly.mem[n]!==0) $fatal(1,"poly");
    endtask
    task automatic clear_alarm;
        clean();
        if (!fault || generate_ready) $fatal(1,"lost alarm");
        wipe_i=1; tick(); wipe_i=0;
        clean();
        if (fault) $fatal(1,"sticky fault");
    endtask
    task automatic generate_key;
        while (!generate_ready) tick();
        generate_i=1; tick(); generate_i=0;
        while (!key_valid && !fault) tick();
        if (fault || raw_word!=64 || words!=8) $fatal(1,"generation");
    endtask
    task automatic request_signature;
        while (!sign_ready) tick();
        sign_i=1; tick(); sign_i=0;
        for (integer n=0;n<message_bytes;n++) begin
            while (!message_ready && !fault) tick();
            if (fault) $fatal(1,"input fault");
            message_valid=1; message_last=n==message_bytes-1; message_byte=n[7:0];
            tick();
            message_valid=0;
        end
    endtask
    initial begin
        repeat(3) tick();
        rst_n=1;
        clean();
        for (integer i=0;i<4;i++) begin
            lifecycle_i=i[1:0]; policy_state_i=i[1:0];
            #1;
            if (generate_ready!==(i==2)) $fatal(1,"lifecycle");
        end
        lifecycle_i=2; policy_state_i=1; tick();
        if (generate_ready) $fatal(1,"mismatch");
        policy_state_i=2; boot_confirmed_i=0; tick();
        if (generate_ready) $fatal(1,"unconfirmed");
        boot_confirmed_i=1; owner_i=0; tick();
        if (generate_ready) $fatal(1,"zero owner");
        owner_i=7; generate_grant_i=0; tick();
        if (generate_ready) $fatal(1,"missing grant");
        generate_grant_i=1;
        generate_key();
        sign_grant_i=0; tick();
        if (sign_ready) $fatal(1,"sign grant");
        sign_grant_i=1; message_bytes=4097; tick();
        if (sign_ready) $fatal(1,"size");
        message_bytes=16;
`ifdef QUARC_SIGN_LANE_XOF
        fd=$fopen("build/managed-sign-lane.bin","wb");
`else
        if (SharedXof) fd=$fopen("build/managed-sign-shared.bin","wb");
        else fd=$fopen("build/managed-sign.bin","wb");
`endif
        if (!fd) $fatal(1,"file");
        for (integer n=0;n<1952;n++) begin
            public_addr=n[10:0];
            tick();
            $fwrite(fd,"%c",public_byte);
        end
        request_signature();
        while (!signature_valid && !fault) tick();
        if (fault || checks!=1 || words!=16) $fatal(1,"verification");
        repeat(5) tick();
        // Losing any permission hides a live key and signature at once. Each
        // pulse ends before the clock edge, so it must leave no trace.
        for (integer n=0;n<11;n++) begin
            case (n)
                0: policy_valid_i=0;
                1: policy_fault_i=1;
                2: lifecycle_fault_i=1;
                3: policy_state_i=3;
                4: lifecycle_i=3;
                5: transition_i=1;
                6: boot_confirmed_i=0;
                7: grant_i=0;
                8: owner_i=8;
                9: wipe_i=1;
                default: raw_fail=1;
            endcase
            #1;
            if ({key_valid,signature_valid,signature_last,signature_byte,public_byte,
                 sign_ready,generate_ready,message_ready} !== 0)
                $fatal(1,"late revocation %0d",n);
            policy_valid_i=1; policy_fault_i=0; lifecycle_fault_i=0; policy_state_i=2;
            lifecycle_i=2; transition_i=0; boot_confirmed_i=1; grant_i=1; owner_i=7;
            wipe_i=0; raw_fail=0;
            #1;
            if (!key_valid || !signature_valid) $fatal(1,"lost permission %0d",n);
            tick();
        end
        signature_ready=1;
        for (integer n=0;n<3309;n++) begin
            while (!signature_valid && !fault) tick();
            if (fault || signature_last!==(n==3308)) $fatal(1,"frame");
            $fwrite(fd,"%c",signature_byte);
            tick();
        end
        signature_ready=0;
        $fclose(fd);
        // Change stored bytes while preserving parity. The signature
        // check must fail before any bytes can leave the service.
        message_bytes=0;
        request_signature();
        while (dut.phase!=dut.BeginCheck && !fault) tick();
        if (fault) $fatal(1,"second signer");
        dut.packet[0] = dut.packet[0] ^ 9'h101;
        while (!fault) tick();
        tick();
        if (checks!=2 || words!=24 || approved) $fatal(1,"bad verdict");
        clear_alarm();
        generate_i=1; tick(); generate_i=0;
        repeat(12) tick();
        owner_i=8; #1;
        if (!fault || key_valid || raw_ready) $fatal(1,"owner switch");
        tick();
        clear_alarm();
        generate_i=1; tick(); generate_i=0;
        repeat(12) tick();
        raw_fail=1; tick(); raw_fail=0;
        clear_alarm();
        $display("PASS managed signing, verified release, owner, entropy and cleanup");
        $finish;
    end
endmodule
`default_nettype wire
