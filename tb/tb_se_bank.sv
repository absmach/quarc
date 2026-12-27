// SPDX-License-Identifier: Apache-2.0
// Check read data at the receiving rising edge, including back-to-back
// bank changes and every byte mask. Start with unknown SRAM contents.
`timescale 1ns/1ps
`default_nettype none
module tb_se_bank;
    logic clk = 0;
    always #20 clk = !clk;
    logic read_en = 0, write_en = 0;
    logic [12:0] addr;
    logic [3:0] be;
    logic [31:0] wdata;
    wire [31:0] rdata;
    quarc_sky130_bank dut (.*);
    logic [31:0] expected [0:8191];
    logic [31:0] response = 0;

    task automatic issue(input logic rd, wr, input logic [12:0] a,
                         input logic [3:0] mask, input logic [31:0] d);
        @(negedge clk);
        read_en = rd;
        write_en = wr;
        addr = a;
        be = mask;
        wdata = d;
        @(posedge clk);
        if (rdata !== response)
            $fatal(1,"SRAM response %h expected %h",rdata,response);
        response = rd ? expected[a] : 0;
        if (wr)
            for (int lane=0;lane<4;lane++)
                if (mask[lane]) expected[a][lane*8+:8] = d[lane*8+:8];
    endtask

    initial begin
        for (int i=0;i<8192;i++)
            issue(0,1,i[12:0],4'hf,32'ha5010000+i);
        for (int i=0;i<8192;i++)
            issue(1,0,{i[3:0],i[12:4]},0,0);
        for (int i=0;i<8192;i++) begin
            issue(0,1,i[12:0],i[3:0],~(32'ha5010000+i));
            issue(1,0,i[12:0],0,0);
        end
        issue(0,0,0,0,0);
        issue(0,0,0,0,0);
        $display("PASS: 8192 SRAM words, pipelined bank switching, byte masks and idle output");
        $finish;
    end
endmodule
`default_nettype wire
