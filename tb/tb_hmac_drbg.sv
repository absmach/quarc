// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns/1ps
module tb_hmac_drbg;
    logic clk=0, rst_n=0, ready=0, seed_valid=0;
    logic [383:0] seed;
    wire start, first, done, valid, need_seed, instantiated;
    wire [31:0] word_out;
    wire [511:0] block_out;
    wire [255:0] digest;
    always #5 clk = !clk;
    quarc_hmac_drbg #(.ReseedInterval(2)) dut (.*);
    quarc_sha256_block hash (.block_in(block_out), .*);
    logic [1663:0] vectors[0:29];
    logic [1023:0] captured;
    task automatic inject(input [383:0] data);
        seed = data;
        seed_valid = 1;
        @(negedge clk);
        seed_valid = 0;
        seed = 0;
        // Four HMAC evaluations including two long key updates.
        repeat (1200) @(negedge clk);
        if (!instantiated || need_seed || valid) $fatal(1,"seed handshake");
    endtask
    task automatic generate_block;
        ready = 1;
        while (!valid) @(negedge clk);
        for (int j=0;j<32;j++) begin
            if (!valid) $fatal(1,"short result");
            captured[1023-32*j-:32] = word_out;
            ready = 0;
            repeat (2) @(negedge clk);
            if (!valid || word_out !== captured[1023-32*j-:32]) $fatal(1,"unstable");
            ready = 1;
            @(negedge clk);
        end
        ready = 0;
        if (valid || word_out !== 0) $fatal(1,"extra output");
    endtask
    initial begin
        $readmemh("tb/vectors/hmac_drbg.mem",vectors);
        for (int i=0;i<30;i++) begin
            rst_n=0;
            @(negedge clk);
            rst_n=1;
            if (!need_seed || instantiated || valid) $fatal(1,"startup");
            inject(vectors[i][1663:1280]);
            if (i>=15) inject({vectors[i][1279:1024],128'b0});
            generate_block();
            generate_block();
            if (captured !== vectors[i][1023:0]) $fatal(1,"CAVP mismatch %0d",i);
            if (!need_seed) $fatal(1,"missing reseed request");
            ready=1;
            repeat (8) begin
                @(negedge clk);
                if (start || valid || word_out !== 0) $fatal(1,"reseed limit");
            end
            ready=0;
        end
        $display("PASS: HMAC_DRBG SHA-256, 30 NIST CAVP cases with and without reseeding");
        $finish;
    end
    initial #2500000 $fatal(1,"generator timeout");
endmodule
`default_nettype wire
