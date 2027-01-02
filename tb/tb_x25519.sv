// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_x25519;
    wire x_clean;
    logic clk=0, rst_n=0, grant=1, abort_op=0, start=0, public_op;
    logic [255:0] scalar, peer, k, u, expected, alice, alice_public;
    wire ready, done, error;
    wire [255:0] public_key, shared;
    string vectors;
    integer fd, cycles, tests=0;
    logic mode;
    localparam logic [255:0] P = (256'd1 << 255) - 19;
    localparam integer Latency = 60 + 255*(60 + 8*78 + 10*348) + 511*348 + 112;
    quarc_x25519 dut (.*);
    always #5 clk=!clk;
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic cleared;
        for (int j=0;j<112;j++) if (dut.bank[j] !== 0) $fatal(1,"RAM residue");
        if ({dut.k,dut.acc,dut.trial,dut.saved,dut.previous,dut.product,dut.carry,
             dut.low,dut.high,dut.total,dut.lq,dut.rq} !== 0 ||
            {done,error,shared,public_key} !== 0) $fatal(1,"private state retained");
    endtask
    task automatic scrub;
        repeat (112) begin
            if ({ready,done,error,shared,public_key} !== 0) $fatal(1,"early release");
            tick();
        end
        cleared();
    endtask
    task automatic launch(input logic pub, input logic [255:0] sk, point);
        if (!ready) $fatal(1,"busy");
        start=1; scalar=sk; peer=point; public_op=pub;
        tick();
        start=0; scalar='1; peer='1; public_op=!pub;
    endtask
    task automatic check(input logic pub, input logic [255:0] sk, point, value);
        launch(pub,sk,point);
        cycles=0;
        while (!done && !error) begin
            if (cycles>=Latency || {ready,public_key,shared} !== 0) $fatal(1,"timing or early output");
            tick();
            cycles++;
        end
        if (cycles!=Latency || error!==(value==0) || done!==(value!=0) ||
            public_key!==(pub ? value : 0) || shared!==(pub ? 0 : value))
            $fatal(1,"case %d clocks %d result %h expected %h",tests,cycles,public_key|shared,value);
        tests++;
        tick();
        cleared();
    endtask
    initial begin
        repeat (3) tick();
        rst_n=1; scrub();
        // A file of public vectors replaces the whole built-in test.
        if ($value$plusargs("vectors=%s",vectors)) begin
            fd=$fopen(vectors,"r");
            if (!fd) $fatal(1,"vectors");
            while ($fscanf(fd,"%d %h %h %h",mode,k,u,expected)==4) check(mode,k,u,expected);
            if (!$feof(fd) || tests==0) $fatal(1,"fixture");
            $display("PASS: %0d X25519 cases from %s",tests,vectors);
            $finish;
        end
        fd=$fopen("tb/vectors/x25519.mem","r");
        if (!fd) $fatal(1,"vectors");
        for (integer n=0;n<8;n++) begin
            if ($fscanf(fd,"%d %h %h %h",mode,k,u,expected)!=4) $fatal(1,"fixture");
            if (n==0) begin alice=k; alice_public=expected; end
            check(mode,k,u,expected);
        end
        $fclose(fd);
        check(0,alice ^ ((256'd3<<254)|7),P+9,alice_public);
        check(0,alice,(256'd1<<255)|9,alice_public);
        check(0,alice,0,0);
        check(0,alice,1,0);
        check(0,alice,P,0);
        // Interrupt multiplication, inversion and a completed private result.
        launch(0,alice,9);
        repeat (450) tick();
        abort_op=1; tick(); abort_op=0; scrub();
        launch(0,alice,9);
        repeat (450) tick();
        grant=0; tick(); scrub();
        grant=1; tick();
        launch(0,alice,9);
        repeat (Latency-500) tick();
        rst_n=0; tick(); rst_n=1; scrub();
        launch(0,alice,9);
        repeat (Latency-1) tick();
        grant=0; tick(); cleared();
        grant=1; tick();
        launch(0,alice,9);
        repeat (Latency) tick();
        if (!done || shared!==alice_public) $fatal(1,"private result");
        grant=0; #1;
        if ({ready,done,error,shared,public_key} !== 0) $fatal(1,"revoked output");
        tick(); cleared(); grant=1; tick();
        if (!ready) $fatal(1,"restart");
        $display("PASS X25519 %0d cases, %0d clocks, grant loss, reset and abort",tests,Latency);
        $finish;
    end
endmodule
`default_nettype wire
