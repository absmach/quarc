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
        for (int n=0;n<16;n++)
            if (dut.hash.w[n] !== 0) $fatal(1,"sample residue");
        if (valid || word_out !== 0 || dut.material !== 0 ||
            dut.drbg.key !== 0 || dut.drbg.result !== 0 || dut.drbg.inner !== 0 ||
            dut.drbg.material !== 0 || dut.digest !== 0 || dut.instantiated ||
            dut.drbg.requests !== 0 || dut.drbg.value !== {32{8'h01}} || dut.hash.busy)
            $fatal(1,"generator state retained");
    endtask
    // Interrupt a fully assembled seed on the exact edge the DRBG would take it.
    task automatic alarm_on_submit(input logic reseeding);
        logic [31:0] base;
        rst_n=0; raw_fail=0; ready=1;
        @(negedge clk);
        base=raw_word;
        rst_n=1;
        do @(negedge clk); while (dut.phase != dut.Submit || dut.instantiated != reseeding);
        if (raw_word-base != (reseeding ? 96 : 64) || dut.material === 0)
            $fatal(1,"incorrect batch at submit");
        raw_fail=1;
        #1;
        if (!fail || raw_ready || valid || word_out !== 0) $fatal(1,"submit not isolated");
        @(negedge clk);
        raw_fail=0;
        repeat (3) begin
            @(negedge clk);
            if (!fail || raw_ready) $fatal(1,"submit alarm lost");
            check_clear();
        end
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
        // Reset after accepting only part of the first raw block.
        wait(dut.index == 7);
        @(negedge clk);
        if (!raw_ready || dut.hash.w[15] === 0) $fatal(1,"partial load missing");
        rst_n=0;
        @(negedge clk);
        check_clear();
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
        raw_fail=0;
        rst_n=0;
        @(negedge clk);
        rst_n=1;
        // Interrupt the first digest while the Store shift is incomplete.
        wait(dut.drbg.state == dut.drbg.Store && dut.drbg.index == 4);
        @(negedge clk);
        if (dut.drbg.result === 0 || valid || word_out !== 0)
            $fatal(1,"partial response isolation");
        raw_fail=1;
        @(negedge clk);
        check_clear();
        alarm_on_submit(0);
        alarm_on_submit(1);
        $display("PASS: private conditioner, startup, automatic reseed, backpressure, alarm and wipe");
        $finish;
    end
endmodule
`default_nettype wire
