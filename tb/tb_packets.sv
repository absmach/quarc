// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_packets;
    wire slot_clean, gcm_clean;
    logic clk=0, por_n=0, rst_n=0, grant=1, close_session=0;
    logic open_session=0, authenticated=1, kem_valid=1, x_valid=1;
    logic [255:0] session0, session1, shared, transcript;
    wire open_ready, active, handles_exhausted, open_error;
    wire [63:0] handle;
    logic [63:0] requested_handle;
    logic start=0, decrypt=0, abort_op=0;
    logic [95:0] rx_iv;
    wire [95:0] tx_iv;
    wire issued, exhausted;
    logic [15:0] aad_bytes=3, data_bytes=20;
    logic [127:0] expected_tag;
    wire ready, done, error;
    logic in_valid=0, in_aad, in_last, out_ready=0;
    logic [127:0] in_data;
    wire in_ready, out_valid, out_tag, out_last;
    wire [4:0] out_bytes;
    wire [127:0] out_data;
    logic [287:0] tx, rx0, rx7, rxmax;
    logic [127:0] empty_tag;
    localparam logic [159:0] Msg = 160'h000102030405060708090a0b0c0d0e0f10111213;
    integer fd;
    quarc_session_packets #(.BlockBits(2)) dut (.*);
    always #5 clk=!clk;
    initial #500000 $fatal(1,"timeout");
    always @(posedge clk) if (rst_n) begin
        if (!out_valid && {out_data,out_bytes,out_last,out_tag} !== 0) $fatal(1,"output leak");
        if (!dut.launch && dut.packet_key !== 0 && !decrypt) $fatal(1,"unexpected TX key");
        if (!active && {ready,issued,out_valid,in_ready,done,error,handle} !== 0) $fatal(1,"closed");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic submit(input logic reading, input logic [95:0] iv,
                          input logic [127:0] tag, input logic deny);
        decrypt=reading; rx_iv=iv; expected_tag=tag;
        while (!ready) tick();
        start=1; #1;
        if (issued!==(!reading && !deny) || (issued && tx_iv!==iv)) $fatal(1,"IV");
        tick(); start=0; rx_iv='1; expected_tag=0; decrypt=!reading;
        if (error!==deny || done || (deny && !ready)) $fatal(1,"admission %h",iv);
    endtask
    task automatic beat(input logic aad, last, input logic [127:0] data);
        in_valid=1; in_aad=aad; in_last=last; in_data=data;
        while (!in_ready) tick();
        tick(); in_valid=0;
    endtask
    task automatic send_body(input logic [159:0] body);
        beat(1,1,{"hdr",104'b0});
        beat(0,0,body[159:32]);
        beat(0,1,{body[31:0],96'b0});
    endtask
    task automatic take(input logic tag,last,input logic [4:0] n,input logic [127:0] value);
        while (!out_valid) tick();
        if ({out_tag,out_last,out_bytes,out_data}!=={tag,last,n,value}) $fatal(1,"peer mismatch");
        out_ready=1; tick(); out_ready=0;
        if (done!==last || error) $fatal(1,"completion");
    endtask
    initial begin
        repeat(3) tick(); por_n=1; rst_n=1; tick();
        fd=$fopen("tb/vectors/packets.mem","r");
        if (!fd) $fatal(1,"fixture");
        for (int i=0;i<2;i++) begin
            if ($fscanf(fd,"%h %h %h %h %h %h %h %h %h",session0,session1,shared,transcript,
                        tx,rx0,rx7,empty_tag,rxmax)!=9) $fatal(1,"read");
            if (!open_ready || handles_exhausted) $fatal(1,"open");
            open_session=1; tick(); open_session=0;
            while (!active) tick();
            if (open_error || exhausted || handle!==64'(i)+1) $fatal(1,"slot");
            requested_handle=handle-1;
            submit(0,0,0,1); submit(1,0,0,1);
            requested_handle=handle;
            submit(0,96'(i)*2,0,0);
            requested_handle=0;
            send_body(Msg);
            take(0,0,16,tx[287:160]); take(0,0,4,{tx[159:128],96'b0}); take(1,1,16,tx[127:0]);
            requested_handle=handle;
            submit(1,96'd1<<64,0,1);
            submit(1,{32'b0,64'hffffffffffffffff},0,1);
            // A forged high serial must not block a lower authentic packet.
            submit(1,7,rx7[127:0]^1,0); send_body(rx7[287:128]);
            while (!error) begin
                if (out_valid || done) $fatal(1,"unauthenticated");
                tick();
            end
            submit(1,0,rx0[127:0],0); send_body(rx0[287:128]);
            take(0,0,16,Msg[159:32]); take(0,1,4,{Msg[31:0],96'b0});
            submit(1,0,rx0[127:0],1);
            if (i==0) begin
                submit(1,7,rx7[127:0],0); send_body(rx7[287:128]);
                take(0,0,16,Msg[159:32]);
                abort_op=1; tick(); abort_op=0;
                if (!error) $fatal(1,"abort");
                submit(1,7,rx7[127:0],1); submit(1,6,0,1);
                data_bytes=0;
                submit(1,8,empty_tag,0); beat(1,1,{"hdr",104'b0});
                while (!done) begin
                    if (out_valid || error) $fatal(1,"empty");
                    tick();
                end
                submit(1,8,empty_tag,1); data_bytes=20;
                submit(1,{32'b0,64'hfffffffffffffffe},rxmax[127:0],0);
                send_body(rxmax[287:128]);
                take(0,0,16,Msg[159:32]); take(0,1,4,{Msg[31:0],96'b0});
                submit(1,{32'b0,64'hfffffffffffffffe},0,1);
                // Closing during TX spends the serial without delivering a tag.
                submit(0,1,0,0); send_body(Msg);
                while (!out_valid) tick();
                close_session=1;
            end else begin
                submit(1,7,rx7[127:0],0); send_body(rx7[287:128]);
                while (!out_valid) tick();
                grant=0;
            end
            #1;
            if ({active,out_valid,out_data,handle}!==0) $fatal(1,"revoked");
            tick(); close_session=0; grant=1;
            if ({dut.slot.tx_key,dut.slot.rx_key,dut.packets.engine.secret}!==0) $fatal(1,"keys");
            repeat(5) tick();
            for (int j=0;j<4;j++) if (dut.packets.engine.quarantine[j]!==0) $fatal(1,"scrub");
        end
        $fclose(fd);
        $display("PASS private packets: peer TX/RX, stale handles, replay, abort, saturation, close and revoke");
        $finish;
    end
endmodule
`default_nettype wire
