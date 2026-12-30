// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_handshake;
    wire exchange_clean, slot_clean, gcm_clean;
    logic clk=0, por_n=0, rst_n=0, grant=1, close_session=0;
    logic bus_req=0, bus_we=0;
    logic [3:0] bus_be=15;
    logic [7:0] bus_addr=0;
    logic [31:0] bus_wdata=0, entropy_word=370;
    wire [31:0] bus_rdata;
    wire bus_ack, irq_done, irq_error, entropy_ready, idle, slot_valid, commit, kem_result;
    wire [255:0] share0, share1;
    logic entropy_valid=1, entropy_fail=0, command_allowed=1;
    kem_private kem (.session_valid(kem_result), .session0(share0), .session1(share1), .*);
    always #5 clk=!clk;
    always @(posedge clk) if (entropy_ready) entropy_word <= entropy_word+1;
    logic [31:0] kat[0:871];
    logic [7:0] fixture[0:10733];
    logic start=0, fresh_scalar=0, proof_valid=0;
    logic [255:0] scalar, peer, pinned_signer, kem_binding;
    logic [7:0] proof_byte;
    wire ready, exhausted, error, challenge_valid, proof_ready;
    wire [63:0] challenge_id;
    wire [255:0] public_key;
    wire open_ready, open_session, authenticated, kem_valid, x_valid;
    wire [255:0] session0, session1, shared, transcript;
    quarc_handshake dut (.*);
    wire active, packet_ready, in_ready, out_valid, packet_error, done, open_error;
    wire [63:0] handle;
    wire [127:0] out_data;
    wire [4:0] out_bytes;
    logic packet_start=0, in_valid=0;
    function automatic [255:0] field(input integer index);
        for (int j=0;j<32;j++) field[255-j*8-:8]=fixture[index+j];
    endfunction
    logic [255:0] packet;
    quarc_session_packets #(.BlockBits(2)) channel (
        .start(packet_start), .ready(packet_ready), .error(packet_error),
        .exhausted(), .handles_exhausted(), .requested_handle(handle),
        .decrypt(1'b1), .abort_op(1'b0), .rx_iv(96'b0), .tx_iv(), .issued(),
        .aad_bytes(16'd0), .data_bytes(16'd4), .expected_tag(packet[223:96]),
        .in_aad(1'b0), .in_last(1'b1), .in_data({packet[255:224],96'b0}),
        .out_ready(1'b1), .out_tag(), .out_last(), .*
    );
    initial #80000000 $fatal(1,"timeout %d %d",dut.phase,dut.pos);
    always @(posedge clk) if (rst_n) begin
        if (!open_session && {session0,session1,shared,transcript}!==0) $fatal(1,"private outputs");
        if (open_session && (transcript!==field(160) || challenge_id!=0)) $fatal(1,"transcript");
        if (packet_error || open_error || exhausted) $fatal(1,"channel");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic write_reg(input [7:0] a,input [31:0] w);
        bus_req=1; bus_we=1; bus_addr=a; bus_wdata=w; tick(); bus_req=0;
    endtask
    task automatic status(input [31:0] expected);
        bus_req=1; bus_we=0; bus_addr=4;
        do tick(); while (bus_rdata==16);
        if (!bus_ack || bus_rdata!==expected) $fatal(1,"kem status %h",bus_rdata);
        bus_req=0;
    endtask
    task automatic launch;
        if (!ready || !kem_result) $fatal(1,"not ready");
        scalar=field(0); peer=field(32); pinned_signer=field(64); kem_binding=field(96);
        start=1; tick(); start=0;
        {scalar,peer,pinned_signer,kem_binding}=0;
    endtask
    task automatic prove_peer(input integer id);
        launch();
        while (!challenge_valid) tick();
        if (public_key!==field(128) || challenge_id!==64'(id)) $fatal(1,"challenge");
        for (int j=0;j<5261;j++) begin
            proof_valid=1; proof_byte=fixture[(id==3 ? 5473 : 212)+j];
            while (!proof_ready) tick();
            tick();
        end
        proof_valid=0;
    endtask
    initial begin
        $readmemh("kat/kem_private.mem",kat);
        $readmemh("tb/vectors/handshake.mem",fixture);
        packet=field(192);
        repeat(4) tick(); por_n=1; rst_n=1;
        status(1);
        write_reg(0,18); status(3);
        for (int j=0;j<296;j++) begin
            bus_req=1; bus_we=0; bus_addr=36; tick(); bus_req=0;
            if (bus_rdata!==kat[j]) $fatal(1,"public key");
        end
        for (int j=0;j<272;j++) write_reg(32,kat[296+j]);
        write_reg(0,17); status(3);
        launch();
        if (!error) $fatal(1,"missing freshness");
        tick(); fresh_scalar=1;
        prove_peer(1);
        while (!active) begin
            if (error) $fatal(1,"peer rejected");
            tick();
        end
        if ({dut.secret,dut.k0,dut.k1,dut.agreement.k}!==0) $fatal(1,"staging");
        while (!packet_ready) tick();
        packet_start=1; tick(); packet_start=0;
        while (!in_ready) tick();
        in_valid=1; tick(); in_valid=0;
        while (!out_valid) tick();
        if (out_bytes!==4 || out_data!=={"test",96'b0}) $fatal(1,"peer plaintext");
        tick(); if (!done) $fatal(1,"packet");
        close_session=1; tick(); close_session=0; tick();
        // Deliberately repeat all test inputs. Challenge 2 must reject proof 1.
        prove_peer(2);
        while (!error) begin
            if (active || open_session) $fatal(1,"replay");
            tick();
        end
        tick();
        if (!ready || {dut.secret,dut.k0,dut.k1}!==0) $fatal(1,"retry");
        // A valid signature over challenge 3 from an unpinned key.
        prove_peer(3);
        while (!dut.verify_done) begin
            if (active || open_session) $fatal(1,"unauthorized open");
            tick();
        end
        if (!dut.verified || dut.signer===field(64)) $fatal(1,"wrong signer fixture");
        tick(); if (!error) $fatal(1,"untrusted signer");
        tick();
        launch(); repeat(100) tick(); grant=0; tick();
        if ({dut.secret,dut.k0,dut.k1,dut.agreement.k,active,open_session}!==0) $fatal(1,"revoke");
        $display("PASS live ML-KEM, X25519, pinned ML-DSA, peer packet, challenge replay and revoke");
        $finish;
    end
endmodule
`default_nettype wire
