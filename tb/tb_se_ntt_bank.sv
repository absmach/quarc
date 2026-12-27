// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_se_ntt_bank;
    logic clk_i = 0, re_i = 0, we_i = 0;
    logic [7:0] raddr_i, waddr_i;
    logic [11:0] wdata_i;
    wire [11:0] rdata_o;
    prim_ram_1r1w dut (.*);
    always #20 clk_i = !clk_i;

    logic [11:0] words [0:255];
    logic [11:0] expected;
    bit valid = 0;
    task automatic issue(input logic rd, wr, input logic [7:0] row,
                         input logic [11:0] value);
        @(negedge clk_i);
        re_i = rd;
        we_i = wr;
        raddr_i = row + 8'd73;
        waddr_i = row;
        wdata_i = value;
        @(posedge clk_i);
        if (valid && rdata_o !== expected)
            $fatal(1,"NTT response %h expected %h",rdata_o,expected);
        if (rd) begin
            expected = words[raddr_i];
            valid = 1;
        end
        if (wr) words[row] = value;
    endtask

    initial begin
        for (int i=0; i<256; i++) issue(0,1,i[7:0],12'hf00+i[11:0]);
        for (int i=0; i<256; i++) begin
            issue(1,1,i[7:0],12'haff-i[11:0]);
            issue(0,0,0,0);
            issue(0,0,0,0);
        end
        for (int i=0; i<256; i++) issue(1,0,i[7:0],0);
        for (int i=0; i<256; i++) issue(0,1,i[7:0],0);
        for (int i=0; i<256; i++) issue(1,0,i[7:0],0);
        issue(0,0,0,0);
        issue(0,0,0,0);
        if (dut.held !== 0) $fatal(1,"stale held coefficient");
        for (int i=0; i<256; i++)
            if (dut.ram.mem[i] !== 0) $fatal(1,"stale SRAM row %d",i);
        $display("PASS: NTT simultaneous access, back-to-back reads, idle hold and cleared rows");
        $finish;
    end
endmodule
`default_nettype wire
