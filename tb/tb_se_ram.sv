// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_se_ram #(parameter bit Compact=0);
    localparam integer Words = Compact ? 4096 : 8192;
    logic clk=0, por_n=0, hold=1, we=1;
    logic [31:0] addr=0, wdata='1;
    wire clean, fault, rvalid;
    wire [31:0] rdata;
    quarc_se_ram #(.Compact(Compact)) dut (
        .rst_n(1'b1), .req(1'b1), .be(4'hf), .*
    );
    always #20 clk=!clk;
    task automatic tick;
        @(negedge clk);
        if (hold && (rvalid || rdata!==0)) $fatal(1,"visible scrub data");
    endtask
    initial begin
        tick();
        for (int i=0;i<Words;i++) dut.ram.mem[i]=i+1;
        por_n=1;
        repeat (2*Words) begin
            tick();
            if (clean || fault) $fatal(1,"early completion");
        end
        tick();
        if (!clean || fault) $fatal(1,"missing completion");
        for (int i=0;i<Words;i++)
            if (dut.ram.mem[i]!==0) $fatal(1,"residue");
        hold=0; addr=(Words-1)*4; tick(); we=0; tick();
        if (!rvalid || rdata!=='1 || clean) $fatal(1,"CPU access");
        // Interrupt readback. A fresh sweep must overwrite from word zero.
        hold=1; repeat (Words+7) tick();
        por_n=0; tick(); dut.ram.mem[0]='1; por_n=1;
        repeat (Words) tick();
        if (dut.ram.mem[0]!==0) $fatal(1,"restart");
        // Corrupt the final word after overwrite, before verification.
        dut.ram.mem[Words-1]=1;
        repeat (Words+1) tick();
        if (!fault || clean) $fatal(1,"missed final word");
        repeat (4) tick();
        if (!fault || clean) $fatal(1,"fault cleared");
        $display("PASS SE RAM %0d words, isolation, interrupted sweep and last-word fault",Words);
        $finish;
    end
endmodule
`default_nettype wire
