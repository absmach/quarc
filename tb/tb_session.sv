// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_session;
    wire slot_clean;
    logic clk=0, por_n=0, rst_n=0, grant=1, close_session=0;
    logic start=0, authenticated=1, kem_valid=1, x_valid=1, request=1, decrypt=0;
    logic [255:0] session0,session1,shared,transcript,tx,rx;
    logic [63:0] requested_handle=1;
    wire ready,active,exhausted,error,key_valid;
    wire [63:0] handle;
    wire [255:0] packet_key;
    localparam integer Latency = 13*66;
    integer fd;
    quarc_session dut (.*);
    always #5 clk=!clk;
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic hidden;
        if ({active,handle,key_valid,packet_key} !== 0) $fatal(1,"early or revoked output");
    endtask
    task automatic cleared;
        hidden();
        if ({dut.ikm,dut.inner,dut.prk,dut.context_hash,dut.tx_key,dut.rx_key,
             dut.hash.digest,dut.hash.a,dut.hash.b,dut.hash.c,dut.hash.d,
             dut.hash.e,dut.hash.f,dut.hash.g,dut.hash.h} !== 0) $fatal(1,"residual state");
        for (int j=0;j<16;j++) if (dut.hash.w[j] !== 0) $fatal(1,"schedule");
    endtask
    task automatic launch;
        if (!ready || exhausted) $fatal(1,"unavailable");
        start=1; tick(); start=0;
        hidden();
    endtask
    task automatic reject;
        launch();
        if (!error || !ready || dut.serial!==0) $fatal(1,"accepted invalid inputs");
        cleared();
    endtask
    initial begin
        repeat (3) tick();
        por_n=1; rst_n=1; tick();
        shared=0; reject();
        shared=1; authenticated=0; reject(); authenticated=1;
        kem_valid=0; reject(); kem_valid=1;
        x_valid=0; reject(); x_valid=1;
        fd=$fopen("tb/vectors/session.mem","r");
        if (!fd) $fatal(1,"fixture");
        for (int i=0;i<5;i++) begin
            if ($fscanf(fd,"%h %h %h %h %h %h",session0,session1,shared,transcript,tx,rx)!=6)
                $fatal(1,"fixture read");
            if (i==0) begin
                launch(); repeat(100) tick(); grant=0; tick(); cleared(); grant=1; tick();
                launch(); repeat(Latency-1) tick(); close_session=1; tick(); cleared();
                close_session=0; tick();
            end
            launch();
            {session0,session1,shared,transcript}=0;
            repeat(Latency-1) begin
                tick(); hidden();
                if (ready || error) $fatal(1,"early ready");
            end
            tick();
            if (!active || handle!==64'(i)+3 || ready || key_valid || packet_key!==0)
                $fatal(1,"stale handle or timing");
            requested_handle=handle; decrypt=0; #1;
            if (!key_valid || packet_key!==tx) $fatal(1,"tx %d",i);
            decrypt=1; #1;
            if (!key_valid || packet_key!==rx || rx===tx) $fatal(1,"rx %d",i);
            request=0; start=1; tick(); start=0;
            if (key_valid || packet_key!==0 || !active || dut.hash.digest!==0 ||
                {dut.ikm,dut.inner,dut.prk,dut.context_hash}!==0) $fatal(1,"open state");
            request=1; #1;
            if (packet_key!==rx) $fatal(1,"overwritten");
            case (i)
                0: rst_n=0;
                1: grant=0;
                default: close_session=1;
            endcase
            #1; hidden(); tick(); cleared();
            rst_n=1; grant=1; close_session=0; tick();
        end
        $fclose(fd);
        $display("PASS session HKDF, 5 pairs, %0d clocks, stale handles, cancellation and reset",Latency);
        $finish;
    end
endmodule
`default_nettype wire
