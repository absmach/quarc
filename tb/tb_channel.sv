// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_channel;
    logic clk=0, por_n=0, rst_n=0, grant=1, close_session=0, begin_exchange=0;
    logic [255:0] pinned_signer, device_id, peer;
    wire available, failed, connected;
    logic raw_valid=1, raw_fail=0;
    logic [31:0] raw_word=1000, entropy_word=370, sign_word=0;
    wire raw_ready, entropy_ready, sign_raw;
    wire key_valid, fault;
    wire pk_valid, ct_ready, challenge_valid, proof_ready;
    wire [31:0] pk_word;
    logic pk_ready=0, ct_valid=0, proof_valid=0;
    logic [31:0] ct_word;
    logic [7:0] proof_byte;
    wire [63:0] challenge_id, handle;
    wire [255:0] public_key;
    wire response_valid, response_last, finish_valid, confirm_ready;
    wire [7:0] response_byte;
    wire [95:0] finish_iv, tx_iv;
    wire [127:0] finish_tag, out_data;
    logic response_ready=0, finish_ready=0, confirm_valid=0;
    logic [127:0] confirm_tag, expected_tag, in_data;
    logic start=1, in_valid=1;
    wire issued, exhausted, ready, done, error, in_ready, out_valid, out_tag, out_last;
    wire [4:0] out_bytes;
    wire generate_ready;
    logic generate_i=0, policy_fault=0;
    quarc_channel_service #(.BlockBits(2), .TimeoutBits(23)) dut (
        .requested_handle(handle), .decrypt(1'b1), .abort_op(1'b0), .rx_iv(96'd1),
        .aad_bytes(16'd0), .data_bytes(16'd4), .in_aad(1'b0), .in_last(1'b1),
        .out_ready(1'b1), .entropy_valid(1'b1), .entropy_fail(1'b0),
        .sign_raw_valid(1'b1), .sign_raw_fail(1'b0),
        .wipe_i(1'b0), .policy_valid_i(1'b1), .policy_fault_i(policy_fault), .lifecycle_fault_i(1'b0),
        .policy_state_i(2'd2), .lifecycle_i(2'd2), .boot_confirmed_i(1'b1), .transition_i(1'b0),
        .owner_i(32'd7), .generate_grant_i(1'b1), .sign_grant_i(1'b1),
        .sign_raw_word(sign_word), .sign_raw_ready(sign_raw), .public_addr(11'b0),
        .public_byte(), .wiped(), .*
    );
    logic [31:0] kat[0:871];
    logic [7:0] fixture[0:5472];
    integer cycles=0, fd;
    logic bad, stall, confirming=0;
    always #5 clk=!clk;
    always @(posedge clk) begin
        cycles <= cycles+1;
        if (raw_ready) raw_word <= raw_word+1;
        if (entropy_ready) entropy_word <= entropy_word+1;
        if (sign_raw) sign_word <= sign_word+1;
        if (rst_n && !connected && {handle,ready,done,error,in_ready,out_valid,out_data,issued,tx_iv}!==0)
            $fatal(1,"early application");
        if (dut.core.open_session && dut.core.transcript!==field(128)) $fatal(1,"digest");
        if (cycles>50000000 || (rst_n && failed && grant && !policy_fault && !stall && !(bad && confirming)))
            $fatal(1,"failure %d channel %d kem %d count %d signature %d",cycles,dut.core.state,dut.service.phase,dut.core.count,dut.signer.phase);
    end
    function automatic [255:0] field(input integer index);
        for (int j=0;j<32;j++) field[255-j*8-:8]=fixture[index+j];
    endfunction
    task automatic tick;
        @(negedge clk);
    endtask
    logic [255:0] tags, packet;
    initial begin
        bad=$test$plusargs("bad");
        stall=$test$plusargs("stall");
        $readmemh("kat/kem_private.mem",kat);
        $readmemh("tb/vectors/channel.mem",fixture);
        device_id=field(0); pinned_signer=field(32); peer=field(64);
        tags=field(160); packet=field(192);
        confirm_tag=tags[127:0] ^ {127'b0,bad};
        expected_tag=packet[223:96]; in_data={packet[255:224],96'b0};
        repeat(4) tick(); por_n=1; rst_n=1;
        while (!generate_ready) tick();
        generate_i=1; tick(); generate_i=0;
        while (!available) tick();
        begin_exchange=1; tick(); begin_exchange=0;
        {device_id,pinned_signer,peer}=0;
        if (stall) begin
            while (!pk_valid) tick();
            while (!failed) tick();
            if (!dut.core.timeout || pk_valid || connected) $fatal(1,"timeout");
            repeat(3) tick();
            if (!available || dut.core.scalar!==0 || dut.kem_enable) $fatal(1,"timeout cleanup");
            $display("PASS stalled peer timeout");
            $finish;
        end
        for (int j=0;j<296;j++) begin
            while (!pk_valid) tick();
            if (j%17==0) repeat(3) tick();
            if (pk_word!==kat[j]) $fatal(1,"public key %d %h %h",j,pk_word,kat[j]);
            pk_ready=1; tick(); pk_ready=0;
        end
        for (int j=0;j<272;j++) begin
            if (j%13==0) repeat(2) tick();
            ct_word=kat[296+j]; ct_valid=1;
            while (!ct_ready) tick();
            tick(); ct_valid=0;
        end
        if ($test$plusargs("revoke")) begin
            while (!dut.core.admit) tick();
            tick();
            if (!key_valid || dut.core.handshake.secret === 0)
                $fatal(1,"handshake capture");
            policy_fault=1; #1;
            if (!fault || !failed || {key_valid,dut.kem_enable,challenge_valid,proof_ready,
                dut.core.open_session,connected} !== 0) $fatal(1,"policy revocation");
            tick();
            if ({dut.core.scalar,dut.core.handshake.secret,dut.core.handshake.k0,
                 dut.core.handshake.k1} !== 0) $fatal(1,"revoked handshake residue");
            $display("PASS policy revocation after handshake capture");
            $finish;
        end
        while (!challenge_valid) tick();
        if (challenge_id!==1 || public_key!==field(96)) $fatal(1,"challenge %h",public_key);
        for (int j=212;j<5473;j++) begin
            proof_valid=1; proof_byte=fixture[j];
            while (!proof_ready) tick();
            tick();
            if (j==300 && $test$plusargs("interrupt")) begin
                close_session=1; #1;
                if (proof_ready || challenge_valid || connected) $fatal(1,"peer cancellation");
                tick(); close_session=0; proof_valid=0;
                while (!available) tick();
                if (!key_valid || dut.core.scalar!==0 || dut.core.slot_active)
                    $fatal(1,"verifier cancellation");
                for (int k=0;k<5200;k++)
                    if (dut.signer.verifier.packed_input[k]!==0) $fatal(1,"proof residue");
                $display("PASS interrupted peer verification");
                $finish;
            end
        end
        proof_valid=0;
        if ($test$plusargs("cancel")) begin
            while (!dut.message_valid) tick();
            repeat(3) tick();
            close_session=1; #1;
            if (response_valid || !dut.sign_cancel || connected) $fatal(1,"sign cancellation");
            tick(); close_session=0;
            repeat(3) tick();
            if (key_valid || connected || dut.core.slot_active || dut.core.scalar!==0)
                $fatal(1,"cancel cleanup");
            $display("PASS private signing cancellation");
            $finish;
        end
        for (int j=0;j<3309;j++) begin
            while (!response_valid) tick();
            // Open only on an actual response. Cancelled simulations must
            // never truncate the artifact left by a completed exchange.
            if (j==0) begin
                fd=$fopen(bad ? "build/channel-bad.bin" : "build/channel.bin","wb");
                if (!fd) $fatal(1,"file");
            end
            if (response_last!==(j==3308)) $fatal(1,"response");
            $fwrite(fd,"%c",response_byte);
            response_ready=1; tick(); response_ready=0;
        end
        $fclose(fd);
        while (!finish_valid) tick();
        repeat(5) tick();
        if (!finish_valid || finish_iv!==0 || finish_tag!==tags[255:128]) $fatal(1,"device finish");
        finish_ready=1; tick(); finish_ready=0;
        while (!confirm_ready) tick();
        confirming=1; confirm_valid=1; tick(); confirm_valid=0;
        while (!connected && !failed) tick();
        if (bad) begin
            if (connected || !failed || fault || dut.core.timeout) $fatal(1,"bad confirmation");
            tick();
            if ({dut.core.packets.slot.tx_key,dut.core.packets.slot.rx_key}!==0) $fatal(1,"key residue");
            $display("PASS rejected invalid confirmation");
        end else begin
            if (!connected || failed) $fatal(1,"no channel");
            while (!ready) tick();
            tick(); start=0;
            while (!in_ready) tick();
            tick(); in_valid=0;
            while (!out_valid) tick();
            if (out_bytes!==4 || out_data!=={"ping",96'b0} || !out_last || out_tag) $fatal(1,"packet");
            tick(); if (!done) $fatal(1,"completion");
            grant=0; #1;
            if (!fault || !failed || {handle,connected,out_valid,ready}!==0) $fatal(1,"revocation");
            tick();
            if ({dut.core.packets.slot.tx_key,dut.core.packets.slot.rx_key,dut.core.scalar}!==0)
                $fatal(1,"revoked keys");
            $display("PASS channel complete in %d cycles",cycles);
        end
        $finish;
    end
endmodule
`default_nettype wire
