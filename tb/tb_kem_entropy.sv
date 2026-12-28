// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns/1ps
module tb_kem_entropy;
    logic clk = 0, rst_n = 0, ready = 0;
    wire valid, fail;
    wire [31:0] word_out;
    always #5 clk = !clk;
    kem_entropy dut (.*);
    integer reads = 0, transfers = 0;
    logic [31:0] expected;
    always @(posedge clk) begin
        if (dut.source.take) begin
            reads <= reads + 1;
            expected <= dut.source.shift;
        end
        if (valid && ready) begin
            if (word_out !== expected) $fatal(1,"wrong entropy word");
            transfers <= transfers + 1;
        end
    end

    task automatic stall_read;
        ready = 1;
        do @(negedge clk); while (!dut.source.take);
        // Withdraw ready before the destructive read completes.
        ready = 0;
        @(negedge clk);
        repeat (12) begin
            if (!valid || word_out !== expected || expected === 0 || dut.source.take)
                $fatal(1,"lost or overwritten response under backpressure");
            @(negedge clk);
        end
    endtask

    initial begin
        repeat (3) @(negedge clk);
        rst_n = 1;
        stall_read();
        ready = 1;
        @(negedge clk);
        if (valid || word_out !== 0 || dut.held_word !== 0 || transfers != 1)
            $fatal(1,"response not consumed once");
        do @(negedge clk); while (transfers < 2);
        if (reads != 2) $fatal(1,"extra reads");
        stall_read();
        force dut.noise = 0;
        do @(negedge clk); while (!fail);
        ready = 1;
        repeat (3) @(negedge clk);
        if (valid || word_out !== 0 || dut.held_word !== 0 || transfers != 2 || !fail)
            $fatal(1,"health failure did not discard held data");
        release dut.noise;
        rst_n = 0;
        repeat (3) @(negedge clk);
        rst_n = 1;
        stall_read();
        rst_n = 0;
        @(negedge clk);
        if (valid || word_out !== 0 || dut.held_word !== 0 || fail)
            $fatal(1,"reset did not discard held data");
        $display("PASS: private entropy stalls, single consumption, health failure and reset");
        $finish;
    end
    initial #2000000 $fatal(1,"entropy timeout");
endmodule
`default_nettype wire
