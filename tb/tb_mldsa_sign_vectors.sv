// SPDX-License-Identifier: Apache-2.0
// Signs every case of +vectors=FILE, written by scripts/wycheproof.py, and
// compares all signature bytes. Seeds and messages force many rejections.
`timescale 1ns/1ps
`default_nettype none
module tb_mldsa_sign_vectors;
    logic clk=0, rst_n=0, random_valid=0, generate_i=0, sign_i=0;
    logic [31:0] random_word=0, message_bytes=0;
    logic [7:0] message_byte=0;
    logic message_valid=0, message_last=0;
    wire random_ready, generate_ready, sign_ready, key_valid, fault, message_ready;
    wire [7:0] public_byte, signature_byte;
    wire signature_valid, signature_last;
    quarc_mldsa_sign dut (.wipe_i(1'b0), .random_fail(1'b0), .public_addr(11'b0), .signature_ready(1'b1), .*);
    always #5 clk=!clk;
    string vectors;
    integer fd, id, size, count=0, tries=0, most=0;
    logic [7:0] secret [0:63], message [0:65535], signature [0:3308];
    always @(posedge clk) if (dut.impl.phase==dut.impl.Check) tries <= tries+1;
    task automatic tick; @(negedge clk); endtask
    task automatic supply(input integer base);
        for (integer n=0;n<32;n+=4) begin
            while (!random_ready) tick();
            random_word={secret[base+n+3],secret[base+n+2],secret[base+n+1],secret[base+n]};
            random_valid=1; tick(); random_valid=0;
        end
    endtask
    initial begin
        if (!$value$plusargs("vectors=%s",vectors)) $fatal(1,"no vectors");
        fd=$fopen(vectors,"rb");
        if (!fd) $fatal(1,"no fixture");
        id=$fgetc(fd);
        while (id!=-1) begin
            size=$fgetc(fd);
            size=size*256+$fgetc(fd);
            for (integer n=0;n<64;n++) secret[n]=8'($fgetc(fd));
            for (integer n=0;n<size;n++) message[n]=8'($fgetc(fd));
            if ($fread(signature,fd)!=3309) $fatal(1,"truncated fixture");
            rst_n=0; tick(); tick(); rst_n=1; tries=0;
            while (!generate_ready) tick();
            generate_i=1; tick(); generate_i=0;
            supply(0);
            while (!sign_ready) tick();
            sign_i=1; message_bytes=size; tick(); sign_i=0;
            supply(32);
            for (integer n=0;n<size;n++) begin
                while (!message_ready) tick();
                message_byte=message[n]; message_last=n==size-1; message_valid=1;
                tick(); message_valid=0;
            end
            for (integer n=0;n<3309;n++) begin
                while (!signature_valid && !fault) tick();
                if (fault || signature_last!==(n==3308) || signature_byte!==signature[n])
                    $fatal(1,"case %0d byte %0d",id,n);
                tick();
            end
            $display("case %0d took %0d attempts",id,tries);
            if (tries>most) most=tries;
            count++;
            id=$fgetc(fd);
        end
        if (count==0) $fatal(1,"empty fixture");
        $display("PASS: %0d ML-DSA-65 signatures from %s, up to %0d attempts",count,vectors,most);
        $finish;
    end
endmodule
`default_nettype wire
