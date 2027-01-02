// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_mldsa_verify;
    logic clk=0, rst_n=0, start=0, abort_i=0, valid=0, last=0;
    logic [31:0] message_bytes;
    logic [7:0] context_bytes, octet;
    wire ready, idle, done, verified;
    wire [255:0] signer_o;
    logic [7:0] packet[0:13707];
    logic external_cases;
    integer fd, length, cycles=0, started=0, verdict, number, value;
    quarc_mldsa_verify dut (.*);
    always #5 clk = !clk;
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (cycles-started > 1000000) $fatal(1,"timeout");
        if (!verified && signer_o !== 0) $fatal(1,"unqualified signer");
        if (verified && !done) $fatal(1,"unqualified result");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic run(input logic accept, input integer cut, input integer cancel);
        if (!idle || verified || done) $fatal(1,"not idle");
        started = cycles;
        start = 1;
        tick();
        start = 0;
        for (integer n=0;n<length-cut;n++) begin
            if (n%83 == 0) begin valid=0; tick(); end
            valid=1;
            octet=packet[n];
            last=n==length-cut-1;
            while (!ready) tick();
            tick();
        end
        valid=0;
        last=0;
        if (cancel != 0) begin
            repeat (15000) tick();
            if (idle || done) $fatal(1,"not executing");
            abort_i = cancel == 1;
            rst_n = cancel != 2;
            tick();
            if (done || verified || ready) $fatal(1,"cancelled output");
            abort_i=0;
            rst_n=1;
            tick();
        end else begin
            while (!done) tick();
            if (verified !== accept) $fatal(1,"case %d got %b expected %b",number,verified,accept);
            $display("case %d verified %b clocks %d",number,verified,cycles-started);
            tick();
        end
        if (!idle || done || verified) $fatal(1,"stale verdict");
    endtask
    string vectors;
    task automatic load;
        verdict=$fgetc(fd);
        if (verdict!=0 && verdict!=1) $fatal(1,"header");
        value=$fgetc(fd);
        context_bytes=value[7:0];
        value=$fgetc(fd);
        message_bytes=(value << 8) | $fgetc(fd);
        length=5261+int'(context_bytes)+message_bytes;
        if (length>13708) $fatal(1,"length");
        for (integer i=0;i<length;i++) begin
            value=$fgetc(fd);
            if (value<0) $fatal(1,"truncated fixture");
            packet[i]=value[7:0];
        end
    endtask
    initial begin
        repeat (3) tick();
        rst_n=1;
        tick();
        // A file of public vectors replaces the whole built-in test.
        if ($value$plusargs("vectors=%s",vectors)) begin
            integer count;
            count=0;
            fd=$fopen(vectors,"rb");
            if (!fd) $fatal(1,"no fixture");
            number=$fgetc(fd);
            while (number!=-1) begin
                load();
                run(verdict[0],0,0);
                count++;
                number=$fgetc(fd);
            end
            if (count==0) $fatal(1,"empty fixture");
            $display("PASS: %0d ML-DSA-65 verifications from %s",count,vectors);
            $finish;
        end
        external_cases=$test$plusargs("openssl");
        if (external_cases) fd=$fopen("build/mldsa-openssl.bin","rb");
        else fd=$fopen("tb/vectors/mldsa65.bin","rb");
        if (!fd) $fatal(1,"no fixture");
        for (integer test_id=(external_cases ? 1 : 31);test_id<=(external_cases ? 5 : 45);test_id++) begin
            number=$fgetc(fd);
            if (number!=test_id) $fatal(1,"header");
            load();
            run(verdict[0],0,0);
            if (number==1) begin
                packet[0] ^= 1;
                run(0,0,0);
            end
            if (number==32) begin
                run(0,1,0);
                run(0,0,1);
                run(0,0,2);
                packet[length-1] ^= 1;
                run(0,0,0);
                packet[length-1] ^= 1;
                packet[1952] ^= 1;
                run(0,0,0);
                packet[1952] ^= 1;
                packet[5261] ^= 1;
                run(0,0,0);
                packet[5261] ^= 1;
                run(1,0,0);
                packet[5255] = 56;
                run(0,0,0);
            end
        end
        if ($fgetc(fd)!=-1) $fatal(1,"unexpected trailing cases");
        $fclose(fd);
        if (external_cases) $display("PASS ML-DSA-65 OpenSSL boundaries and changed public key");
        else $display("PASS ML-DSA-65 ACVP cases 31-45, mutations, truncation, abort and reset");
        $finish;
    end
endmodule
`default_nettype wire
