// SPDX-License-Identifier: Apache-2.0
// Simulation only. Capture accepted words at both sides of the conditioner
// for offline comparison. The simulated noise source uses $random.
`timescale 1ns/1ps
`default_nettype none
module tb_crypto_reseed;
    logic clk = 0, rst_n = 0, grant = 0, ready = 0;
    wire raw_ready, raw_valid, raw_fail, valid, fail;
    wire [31:0] raw_word, word_out;
    kem_entropy source (.clk, .rst_n, .ready(raw_ready), .valid(raw_valid),
                        .fail(raw_fail), .word_out(raw_word));
    quarc_random dut (.rst_n(rst_n && grant), .*);
    always #5 clk = !clk;
    integer trace_file, cycles = 0, collected = 0, delivered = 0;
    localparam integer Boundary = 1024*32;
    localparam integer Total = Boundary+32;
    logic stalled = 0, inject = 0;
    logic [31:0] held;
    always @(posedge clk) begin
        cycles <= cycles + 1;
        // Include 16 word loads per hash and eight stores per output digest.
        if (cycles > 2600000) $fatal(1,"reseed timeout");
        if (!valid && word_out !== 0) $fatal(1,"invalid output visible");
        if (fail && !inject) $fatal(1,"unexpected health alarm");
        if (stalled && !fail && (!valid || word_out !== held))
            $fatal(1,"stalled output changed at %d",delivered);
        stalled <= valid && !ready;
        held <= word_out;
        if (raw_valid && raw_ready) begin
            if (delivered != (collected < 64 ? 0 : Boundary) || collected >= 96)
                $fatal(1,"unexpected seed transfer %d at %d",collected,delivered);
            $fdisplay(trace_file,"S %08x",raw_word);
            collected <= collected + 1;
        end
        if (valid && collected != (delivered < Boundary ? 64 : 96))
            $fatal(1,"output before complete seed");
        if (valid && ready) begin
            $fdisplay(trace_file,"O %08x",word_out);
            delivered <= delivered + 1;
        end
    end
    task automatic check_clear;
        if (!fail || raw_ready || valid || word_out !== 0 || dut.instantiated ||
            dut.drbg.key !== 0 || dut.drbg.value !== {32{8'h01}} ||
            dut.drbg.material !== 0 || dut.drbg.inner !== 0 || dut.drbg.result !== 0 ||
            dut.drbg.requests !== 0 || dut.material !== 0 ||
            dut.digest !== 0 || dut.hash.busy ||
            {dut.hash.a,dut.hash.b,dut.hash.c,dut.hash.d,
             dut.hash.e,dut.hash.f,dut.hash.g,dut.hash.h} !== 0)
            $fatal(1,"alarm failed to clear private state");
        for (integer n=0;n<16;n++)
            if (dut.hash.w[n] !== 0) $fatal(1,"schedule residue");
    endtask
    initial begin
        trace_file = $fopen("build/crypto-reseed.trace","w");
        if (!trace_file) $fatal(1,"cannot open trace");
        repeat (3) @(negedge clk);
        rst_n = 1;
        grant = 1;
        ready = 1;
        while (delivered < Boundary-1) begin
            @(negedge clk);
            ready = cycles % 7 != 0;
        end
        ready = 0;
        repeat (128) begin
            @(negedge clk);
            if (!valid || raw_ready || dut.need_seed) $fatal(1,"early reseed");
        end
        ready = 1;
        while (delivered < Total) @(negedge clk);
        // Stall the following request and let the actual health monitor
        // detect a stuck source, including while no raw input is requested.
        while (!valid) @(negedge clk);
        ready = 0;
        inject = 1;
        force source.noise = 0;
        while (!raw_fail) @(negedge clk);
        if (!fail || valid || raw_ready || word_out !== 0) $fatal(1,"alarm leak");
        @(negedge clk);
        check_clear();
        release source.noise;
        grant = 0;
        repeat (3) @(negedge clk);
        grant = 1;
        ready = 1;
        repeat (10) begin
            @(negedge clk);
            check_clear();
        end
        if (collected != 96 || delivered != Total) $fatal(1,"wrong transfer count");
        $fclose(trace_file);
        $display("PASS default reseed interval, stalls, stuck source and grant reset");
        $finish;
    end
endmodule
`default_nettype wire
