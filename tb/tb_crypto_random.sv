// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns/1ps
module tb_crypto_random;
    logic clk=0, rst_n=0, raw_valid=0, raw_fail=0, ready=0;
    logic [31:0] raw_word=0;
    wire raw_ready, valid, fail;
    wire [31:0] word_out;
    logic [31:0] expected[0:63];
    always #5 clk = !clk;
    quarc_random #(.ReseedInterval(1)) dut (.*);
    integer cycles=0;
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (raw_valid && raw_ready) raw_word <= raw_word + 1;
        if (cycles > 20000) $fatal(1,"timeout");
    end
    always @(negedge clk) raw_valid <= cycles % 3 != 0;
    task automatic check_clear;
        if (valid || word_out !== 0 || dut.samples !== 0 || dut.material !== 0 ||
            dut.drbg.key !== 0 || dut.drbg.result !== 0 || dut.drbg.inner !== 0 ||
            dut.drbg.material !== 0 || dut.digest !== 0 || dut.instantiated)
            $fatal(1,"generator state retained");
    endtask
    initial begin
        $readmemh("build/crypto-random.mem",expected);
        repeat (3) @(negedge clk);
        rst_n=1;
        ready=1;
        for (int i=0;i<64;i++) begin
            while (!valid) @(negedge clk);
            if (raw_word != (i < 32 ? 64 : 96) || word_out !== expected[i])
                $fatal(1,"seed consumption or output mismatch %0d",i);
            if (i==63) begin
                ready=0;
                raw_fail=1;
                #1;
                if (!fail || valid || word_out !== 0 || raw_ready) $fatal(1,"alarm isolation");
            end
            @(negedge clk);
        end
        raw_fail=0;
        ready=1;
        repeat (8) begin
            @(negedge clk);
            if (!fail || raw_ready) $fatal(1,"alarm not sticky");
            check_clear();
        end
        rst_n=0;
        @(negedge clk);
        rst_n=1;
        wait(dut.hash.busy);
        @(negedge clk);
        rst_n=0;
        @(negedge clk);
        check_clear();
        rst_n=1;
        wait(dut.instantiated && dut.hash.busy);
        @(negedge clk);
        raw_fail=1;
        @(negedge clk);
        check_clear();
        $display("PASS: private conditioner, startup, automatic reseed, backpressure, alarm and wipe");
        $finish;
    end
endmodule
`default_nettype wire
