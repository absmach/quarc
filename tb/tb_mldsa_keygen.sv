// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_mldsa_keygen;
    logic clk=0, rst_n=0, start=0, wipe_i=0, random_fail=0, random_valid=0;
    logic [31:0] random_word;
    wire random_ready, idle, key_valid;
    logic [10:0] public_addr=0;
    logic signer_read=0;
    logic [11:0] signer_addr=0;
    wire [7:0] public_byte, signer_byte;
    logic conditioned=0, alarm=0;
    logic [31:0] raw_word=0;
    wire [31:0] generated;
    wire raw_ready, generated_valid, failed;
    quarc_random source (.clk, .rst_n(rst_n && conditioned), .raw_valid(1'b1),
        .raw_fail(alarm), .raw_word, .raw_ready, .ready(random_ready && conditioned),
        .valid(generated_valid), .fail(failed), .word_out(generated));
    always @(posedge clk) if (raw_ready) raw_word <= raw_word+1;
    quarc_mldsa_keygen dut (.random_word(conditioned ? generated : random_word),
        .random_valid(conditioned ? generated_valid : random_valid),
        .random_fail(conditioned ? failed : random_fail), .*);
    integer fd, cycles=0;
    logic [7:0] vector_bytes [0:6015];
    always #5 clk=!clk;
    always @(posedge clk) begin
        cycles <= cycles+1;
        if (cycles>1000000) $fatal(1,"timeout %d",dut.impl.phase);
        if (dut.impl.phase==dut.impl.FeedMatrix && dut.impl.pos < 32 &&
            dut.impl.incoming !== dut.impl.pk[dut.impl.pos[10:0]])
            $fatal(1,"matrix seed byte %d",dut.impl.pos);
        if (!key_valid && (public_byte!==0 || signer_byte!==0)) $fatal(1,"early output");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic check_workspace;
        for (integer n=0;n<2048;n++) if (dut.impl.poly.mem[n]!==0) $fatal(1,"poly %d",n);
        if (dut.impl.prime!==0 || dut.impl.local_engine.xof.sponge!==0 || dut.impl.poly.product!==0 ||
            dut.impl.local_engine.xof.permutation.state_r!==0 || dut.impl.seed_word!==0) $fatal(1,"workspace");
    endtask
    task automatic erased;
        while (!idle) tick();
        check_workspace();
        for (integer n=0;n<4032;n++) if (dut.impl.sk[n]!==0) $fatal(1,"secret %d",n);
        for (integer n=0;n<1952;n++) if (dut.impl.pk[n]!==0) $fatal(1,"public %d",n);
    endtask
    task automatic generate_key;
        start=1;
        tick();
        start=0;
        for (integer n=0;n<32;n+=4) begin
            while (!random_ready) tick();
            repeat(2) tick();
            random_word={vector_bytes[n+3],vector_bytes[n+2],vector_bytes[n+1],vector_bytes[n]};
            random_valid=1;
            tick();
            random_valid=0;
        end
    endtask
    initial begin
        fd=$fopen("tb/vectors/mldsa-keygen.bin","rb");
        repeat(3) tick();
        rst_n=1;
        erased();
        for (integer k=0;k<3;k++) begin
            if ($fread(vector_bytes,fd)!=6016) $fatal(1,"fixture");
            if (k==2) begin
                conditioned=1;
                start=1;
                tick();
                start=0;
            end else begin
                generate_key();
                repeat(6000) tick();
                random_fail=1;
                tick();
                random_fail=0;
                erased();
                generate_key();
            end
            while (!key_valid) tick();
            check_workspace();
            signer_read=1;
            for (integer n=0;n<4032;n++) begin
                signer_addr=n[11:0];
                public_addr=n[10:0];
                tick();
                if (n<1952 && public_byte!==vector_bytes[32+n])
                    $fatal(1,"pk %d got %h expected %h",n,public_byte,vector_bytes[32+n]);
                if (signer_byte!==vector_bytes[1984+n])
                    $fatal(1,"sk %d got %h expected %h",n,signer_byte,vector_bytes[1984+n]);
            end
            if (conditioned && raw_word!=64) $fatal(1,"entropy consumption");
            public_addr=1952;
            signer_addr=4032;
            tick();
            if (signer_byte!==0 || public_byte!==0) $fatal(1,"range");
            public_addr=0;
            signer_addr=0;
            tick();
            if (conditioned) alarm=1;
            else wipe_i=1;
            #1;
            if (key_valid || public_byte!==0 || signer_byte!==0) $fatal(1,"wipe");
            tick();
            if (conditioned) begin
                alarm=0;
                tick();
                if (!failed || key_valid) $fatal(1,"sticky health fault");
                conditioned=0;
            end
            wipe_i=0;
            erased();
        end
        $fclose(fd);
        // Matrix sampling must reject Q itself. Random seeds almost never
        // reach this value. Bit 23 of each sample is discarded.
        for (integer n=0;n<4;n++) begin
            force dut.impl.valid = 1'b1;
            force dut.impl.octet = n[1] ? 8'hff : 8'h7f;
            dut.impl.sample = n[0] ? 16'he001 : 16'he000;
            dut.impl.part = 2;
            dut.impl.phase = dut.impl.Matrix;
            tick();
            if (dut.impl.phase !== (n[0] ? dut.impl.Matrix : dut.impl.Product))
                $fatal(1,"matrix sample boundary %0d",n);
            release dut.impl.valid;
            release dut.impl.octet;
            rst_n=0; tick(); rst_n=1;
            erased();
        end
        $display("PASS ML-DSA-65 OpenSSL keygen, entropy failure and erasure");
        $finish;
    end
endmodule
`default_nettype wire
