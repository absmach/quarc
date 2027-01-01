// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_channel #(parameter integer NegotiationBits=23);
    wire kem_clean, exchange_clean, slot_clean, gcm_clean;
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
    localparam integer PacketBits=10, Budget=1<<PacketBits;
    logic start=1, in_valid=1, out_ready=1, abort_op=0, decrypt=1;
    wire issued, exhausted, ready, done, error, in_ready, out_valid, out_tag, out_last;
    wire [4:0] out_bytes;
    logic host;
    logic [95:0] rx_iv=96'd1;
    logic [10:0] public_addr=0;
    wire [7:0] public_byte;
    wire generate_ready;
    logic generate_i=0, policy_fault=0, wrong_handle=0;
`ifdef QUARC_SE_STATUS
    `include "tb/se_status.svh"
`endif
    quarc_channel_service #(.BlockBits(2), .TimeoutBits(NegotiationBits), .PacketTimeoutBits(PacketBits)) dut (
`ifdef QUARC_CHANNEL_SHARED
        .public_id(),
`endif
`ifdef QUARC_SE_STATUS
        .begin_exchange(se_begin), .peer(se_peer), .close_session(se_close),
        .pk_ready(se_pk_ready), .ct_valid(se_ct_valid), .ct_word(se_ct_word),
        .proof_valid(se_proof_valid), .proof_byte(se_proof_byte),
        .response_ready(se_response_ready), .finish_ready(se_finish_ready),
        .confirm_valid(se_confirm_valid), .confirm_tag(se_confirm_tag),
        .requested_handle, .aad_bytes, .data_bytes, .in_aad, .in_last,
        .start(se_start), .decrypt(se_decrypt), .abort_op(se_abort), .rx_iv(se_iv),
        .expected_tag(se_tag), .in_data(se_data), .in_valid(se_valid), .out_ready(se_ready),
`else
        .requested_handle(handle ^ {wrong_handle,63'b0}),
        .aad_bytes(16'd0), .data_bytes(16'd4), .in_aad(1'b0), .in_last(1'b1),
`endif
        .entropy_valid(1'b1), .entropy_fail(1'b0),
        .sign_raw_valid(1'b1), .sign_raw_fail(1'b0),
        .wipe_i(1'b0), .policy_valid_i(1'b1), .policy_fault_i(policy_fault), .lifecycle_fault_i(1'b0),
        .policy_state_i(2'd2), .lifecycle_i(2'd2), .boot_confirmed_i(1'b1), .transition_i(1'b0),
        .owner_i(32'd7), .generate_grant_i(1'b1), .sign_grant_i(1'b1),
        .sign_raw_word(sign_word), .sign_raw_ready(sign_raw), .wiped(), .*
    );
    logic [31:0] kat[0:871];
    logic [7:0] fixture[0:5472];
    integer cycles=0, fd=0;
    logic bad, stall, confirming=0, withdrawn=0;
    always #5 clk=!clk;
    always @(posedge clk) begin
        cycles <= cycles+1;
        if (raw_ready) raw_word <= raw_word+1;
        if (entropy_ready) entropy_word <= entropy_word+1;
        if (sign_raw) sign_word <= sign_word+1;
        if (rst_n && !connected && {handle,ready,done,error,in_ready,out_valid,out_data,issued,tx_iv}!==0)
            $fatal(1,"early application");
        if (!host && dut.core.open_session && dut.core.transcript!==field(128)) $fatal(1,"digest");
        if (cycles>80000000 || (rst_n && failed && grant && !policy_fault && !withdrawn && !stall && !(bad && confirming)))
            $fatal(1,"failure %d channel %d kem %d count %d signature %d",cycles,dut.core.state,dut.service.phase,dut.core.count,dut.signer.phase);
    end
    function automatic [255:0] field(input integer index);
        for (int j=0;j<32;j++) field[255-j*8-:8]=fixture[index+j];
    endfunction
    task automatic tick;
        @(negedge clk);
    endtask
    // Simulation-only byte stream. The host sees public ports and packets.
    function automatic [7:0] host_byte();
        logic [7:0] value;
        if ($fscanf(32'h80000000,"%h",value)!=1) $fatal(1,"host input");
        host_byte=value;
    endfunction
    task automatic enroll;
        $write("identity ");
        for (int j=0;j<1952;j++) begin
            public_addr=j[10:0]; tick();
            $write("%02x",public_byte);
        end
        $display(""); $fflush();
        for (int j=0;j<32;j++) device_id[255-8*j-:8]=host_byte();
        for (int j=0;j<32;j++) pinned_signer[255-8*j-:8]=host_byte();
`ifndef QUARC_SE_STATUS
        for (int j=0;j<32;j++) peer[8*j+:8]=host_byte();
`endif
    endtask
    task automatic check_reply;
        logic [95:0] nonce;
        logic [31:0] ciphertext;
        logic [127:0] auth_tag;
        integer reply;
        decrypt=0; wrong_handle=1;
        while (!ready) tick();
        start=1; #1;
        if ({issued,tx_iv,in_ready,out_valid}!==0) $fatal(1,"invalid handle accepted");
        tick(); start=0;
        if (!error || done || !connected) $fatal(1,"handle rejection");
        wrong_handle=0; tick();
        while (!ready) tick();
        start=1; #1;
        if (!issued || tx_iv!==1) $fatal(1,"reply IV");
        nonce=tx_iv;
        tick(); start=0;
        in_data={"pong",96'b0}; in_valid=1;
        while (!in_ready) tick();
        tick(); in_valid=0;
        while (!out_valid) tick();
        if (out_tag || out_last || out_bytes!==4 || out_data[95:0]!==0)
            $fatal(1,"reply framing");
        ciphertext=out_data[127:96];
        tick();
        while (!out_valid) tick();
        if (!out_tag || !out_last || out_bytes!==16) $fatal(1,"reply tag");
        auth_tag=out_data;
        tick();
        if (!done || error) $fatal(1,"reply completion");
        if (host) begin
            $display("reply %024h%08h%032h",nonce,ciphertext,auth_tag);
            $fflush();
        end else begin
            reply=$fopen("build/channel-reply.hex","w");
            if (!reply) $fatal(1,"reply file");
            $fdisplay(reply,"%024h%08h%032h",nonce,ciphertext,auth_tag);
            $fclose(reply);
        end
    endtask
    task automatic withdraw_plaintext;
        out_ready=0;
        repeat (3) tick();
        if (!out_valid || out_data!=={"ping",96'b0}) $fatal(1,"stalled plaintext");
        policy_fault=1; #1;
        if (!failed || !fault || {connected,handle,ready,done,error,issued,tx_iv,
                in_ready,out_valid,out_data,out_bytes,out_last,out_tag}!==0)
            $fatal(1,"withdrawn output");
        tick();
        if ({dut.core.packets.slot.tx_key,dut.core.packets.slot.rx_key,
             dut.core.packets.packets.engine.secret,dut.core.packets.packets.engine.q}!==0)
            $fatal(1,"withdrawn register residue");
        withdrawn=1; policy_fault=0; out_ready=1;
        repeat (4) tick();
        for (int i=0;i<4;i++)
            if (dut.core.packets.packets.engine.quarantine[i]!==0) $fatal(1,"plaintext residue");
        if (!fault || connected || out_valid || key_valid) $fatal(1,"resumed withdrawn session");
        $display("PASS policy withdrawal during stalled plaintext and RAM erasure");
    endtask
    task automatic check_deadline;
        integer accepted;
        logic [63:0] original;
        original=handle;
        start=0; in_valid=0; out_ready=0;
        repeat (Budget+1) tick();
        if (!connected || !ready || error || dut.core.packet_busy) $fatal(1,"idle deadline");

        // No ciphertext arrived. The same RX IV must still be usable.
        start=1; tick(); start=0; accepted=cycles;
        while (!error) begin
            if (cycles-accepted >= Budget || done || out_valid || !connected)
                $fatal(1,"input stall");
            tick();
        end
        if (cycles-accepted != Budget || handle!==original) $fatal(1,"input deadline");
        while (!ready) tick();
        start=1; tick(); start=0; accepted=cycles;
        in_valid=1;
        while (!in_ready) tick();
        tick(); in_valid=0;
        while (!out_valid) begin
            if (error || done) $fatal(1,"retry");
            tick();
        end
        // Verified plaintext has been presented. Stalling cannot undo it.
        while (cycles-accepted < Budget-1) begin
            if (!out_valid || out_data!=={"ping",96'b0}) $fatal(1,"output stall");
            tick();
        end
        out_ready=1; #1;
        if ({out_valid,out_data,done,in_ready}!==0) $fatal(1,"late transfer");
        tick();
        if (!error || done || !connected || handle!==original) $fatal(1,"output deadline");
        while (!ready) tick();
        start=1; tick(); start=0;
        if (!error || out_valid) $fatal(1,"replay after timeout");

        // Timeout and manual cancellation each spend their transmit IV.
        decrypt=0; tick();
        while (!ready) tick();
        start=1; #1;
        if (!issued || tx_iv!==1) $fatal(1,"first TX");
        tick(); start=0;
        repeat (Budget) tick();
        if (!error || !connected) $fatal(1,"TX deadline");
        while (!ready) tick();
        start=1; #1;
        if (!issued || tx_iv!==2) $fatal(1,"reused TX");
        tick(); start=0;
        while (!in_ready) tick();
        abort_op=1; tick(); abort_op=0;
        if (!error || !connected) $fatal(1,"manual abort");
        while (!ready) tick();
        start=1; #1;
        if (!issued || tx_iv!==3) $fatal(1,"reused aborted TX");
        tick(); start=0; accepted=cycles;
        in_valid=1;
        while (!in_ready) tick();
        tick(); in_valid=0;
        while (!out_tag) begin
            if (error || done) $fatal(1,"missing tag");
            tick();
        end
        // Accept the tag on the last legal edge before the deadline.
        out_ready=0;
        while (cycles-accepted < Budget-2) tick();
        if (!out_valid || !out_tag) $fatal(1,"early timeout");
        out_ready=1; tick();
        if (!done || error) $fatal(1,"lost completion");
        tick();
        if (error || dut.core.packet_busy) $fatal(1,"late timeout");
        while (!ready) tick();
        start=1; tick(); start=0;
        repeat (Budget-1) tick();
        close_session=1; #1;
        if ({connected,handle,done,error,issued,ready,in_ready,out_valid}!==0)
            $fatal(1,"close at deadline");
        tick();
        if ({dut.core.packet_busy,dut.core.packets.slot.tx_key,dut.core.packets.slot.rx_key}!==0)
            $fatal(1,"close residue");
        $display("PASS packet deadlines, retry, replay, TX serials, abort and close");
    endtask
    logic [255:0] tags, packet;
    initial begin
        bad=$test$plusargs("bad");
        stall=$test$plusargs("stall");
        host=$test$plusargs("host");
        if (!host) begin
            $readmemh("kat/kem_private.mem",kat);
            $readmemh("tb/vectors/channel.mem",fixture);
            device_id=field(0); pinned_signer=field(32); peer=field(64);
            tags=field(160); packet=field(192);
            confirm_tag=tags[127:0] ^ {127'b0,bad};
            expected_tag=packet[223:96]; in_data={packet[255:224],96'b0};
        end
        repeat(4) tick(); por_n=1; rst_n=1;
        while (!generate_ready) tick();
        generate_i=1; tick(); generate_i=0;
        while (!available) tick();
        if (host) enroll();
`ifdef QUARC_SE_STATUS
        status_loop();
        $finish; tick();
`endif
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
        if (host) $write("kem ");
        for (int j=0;j<296;j++) begin
            while (!pk_valid) tick();
            if (j%17==0) repeat(3) tick();
            if (host) $write("%02x%02x%02x%02x",pk_word[7:0],pk_word[15:8],pk_word[23:16],pk_word[31:24]);
            else if (pk_word!==kat[j]) $fatal(1,"public key %d %h %h",j,pk_word,kat[j]);
            pk_ready=1; tick(); pk_ready=0;
        end
        if (host) begin $display(""); $fflush(); end
        for (int j=0;j<272;j++) begin
            if (j%13==0) repeat(2) tick();
            if (host) begin
                for (int i=0;i<4;i++) ct_word[8*i+:8]=host_byte();
            end else ct_word=kat[296+j];
            ct_valid=1;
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
        if (host) begin
            $write("challenge %016h",challenge_id);
            for (int j=0;j<32;j++) $write("%02x",public_key[8*j+:8]);
            $display(""); $fflush();
        end else if (challenge_id!==1 || public_key!==field(96)) $fatal(1,"challenge %h",public_key);
        for (int j=212;j<5473;j++) begin
            proof_valid=1;
            if (host) proof_byte=host_byte();
            else proof_byte=fixture[j];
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
        if (host) $write("signature ");
        for (int j=0;j<3309;j++) begin
            while (!response_valid) tick();
            // Open only on an actual response. Cancelled simulations must
            // never truncate the artifact left by a completed exchange.
            if (!host && j==0 && !$test$plusargs("deadline") && !$test$plusargs("withdraw")) begin
                fd=$fopen(bad ? "build/channel-bad.bin" : "build/channel.bin","wb");
                if (!fd) $fatal(1,"file");
            end
            if (response_last!==(j==3308)) $fatal(1,"response");
            if (host) $write("%02x",response_byte);
            else if (fd) $fwrite(fd,"%c",response_byte);
            response_ready=1; tick(); response_ready=0;
        end
        if (host) begin $display(""); $fflush(); end
        if (fd) $fclose(fd);
        while (!finish_valid) tick();
        repeat(5) tick();
        if (host) begin
            $display("finish %024h%032h",finish_iv,finish_tag); $fflush();
            for (int j=0;j<16;j++) confirm_tag[127-8*j-:8]=host_byte();
        end else if (!finish_valid || finish_iv!==0 || finish_tag!==tags[255:128]) $fatal(1,"device finish");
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
            if (host) begin
                $display("connected"); $fflush();
                for (int j=0;j<12;j++) rx_iv[95-8*j-:8]=host_byte();
                in_data=0;
                for (int j=0;j<4;j++) in_data[127-8*j-:8]=host_byte();
                for (int j=0;j<16;j++) expected_tag[127-8*j-:8]=host_byte();
            end
            if ($test$plusargs("deadline")) begin
                check_deadline();
                $finish;
            end
            while (!ready) tick();
            tick(); start=0;
            while (!in_ready) tick();
            tick(); in_valid=0;
            while (!out_valid) tick();
            if (out_bytes!==4 || out_data!=={"ping",96'b0} || !out_last || out_tag) $fatal(1,"packet");
            if ($test$plusargs("withdraw")) begin
                withdraw_plaintext();
                $finish;
            end
            tick(); if (!done) $fatal(1,"completion");
            check_reply();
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
