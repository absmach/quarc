// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_key_fram;
    logic clk = 0, por_n = 0, req = 0, write = 0, bank = 0, miso = 0;
    logic [8:0] index = 0;
    logic [127:0] wdata = 0;
    wire idle, done, fault, cs_n, sck, mosi;
    wire [127:0] rdata;
    quarc_key_fram dut (.*);
    always #20 clk = !clk;
    initial #4000000 $fatal(1,"TIMEOUT");

    // Four clocks deselected between commands: 160 ns in this 25 MHz bench.
    realtime released = 0;
    always @(posedge cs_n) released = $realtime;
    always @(negedge cs_n) if ($realtime - released < 159.0) $fatal(1,"deselect time");

    // Check complete MSB-first frames, including the two address bytes.
    task automatic frame(input integer length, input logic [151:0] expected,
                         input logic [151:0] response);
        @(negedge cs_n);
        if (sck !== 0) $fatal(1,"CPOL");
        for (integer b=length-1;b>=0;b--) begin
            miso = response[b];
            @(posedge sck);
            if (cs_n || mosi !== expected[b]) $fatal(1,"frame bit %d",b);
            @(negedge sck);
        end
        miso = 0;
        @(posedge cs_n);
    endtask
    task automatic boot(input logic [7:0] status);
        por_n = 0;
        repeat (2) @(negedge clk);
        por_n = 1;
        repeat (16384) begin
            @(negedge clk);
            if (!cs_n || idle) $fatal(1,"startup delay");
        end
        frame(8,152'h04,0);
        frame(16,152'h0500,{144'b0,status});
        repeat (2) @(negedge clk);
    endtask
    task automatic transfer(input logic which, input logic [8:0] idx,
                            input logic [15:0] address);
        if (!idle) $fatal(1,"unavailable");
        bank = which;
        index = idx;
        wdata = {address,112'h0123456789abcdef0123456789ab};
        req = 1;
        write = 1;
        frame(8,152'h06,0);
        frame(16,152'h0500,152'h02);
        frame(152,{8'h02,address,wdata},0);
        frame(16,152'h0500,0);
        @(negedge clk);
        while (!done) @(negedge clk);
        if (rdata !== 0) $fatal(1,"write response");
        write = 0;
        frame(152,{8'h03,address,128'b0},{24'b0,wdata});
        @(negedge clk);
        while (!done) @(negedge clk);
        if (rdata !== wdata) $fatal(1,"read response");
        req = 0;
        @(negedge clk);
        if (!idle || rdata !== 0) $fatal(1,"read data retained");
    endtask
    initial begin
        boot(8'hff);
        if (!fault || idle) $fatal(1,"floating MISO accepted");
        boot(0);
        transfer(0,0,16'h2000);
        transfer(0,272,16'h3100);
        transfer(1,0,16'h4000);
        transfer(1,272,16'h5100);
        req = 1;
        index = 273;
        repeat (4) @(negedge clk);
        if (!fault || !cs_n || done) $fatal(1,"invalid address");
        $display("PASS F-RAM startup, both bank boundaries and address rejection");
        $finish;
    end
endmodule
`default_nettype wire
