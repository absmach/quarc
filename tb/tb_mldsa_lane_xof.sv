// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_mldsa_lane_xof;
    logic clk=0, rst_n=0, clear=0, shake128=0, absorb=0, finish=0, take=0;
    logic [7:0] octet=0;
    wire ready, valid;
    wire [7:0] out;
    integer fd;
    quarc_mldsa_lane_xof dut (.*);
    always #5 clk=!clk;
    initial #10000000 $fatal(1,"SHAKE timeout");

    task automatic restart;
        clear=1;
        @(negedge clk);
        clear=0;
        if (!ready || valid || out !== 0 ||
            {dut.sponge,dut.columns,dut.row_start,dut.partial} !== 0)
            $fatal(1,"SHAKE residue");
    endtask
    task automatic run(input integer length);
        logic [7:0] held;
        restart();
        for (integer n=0;n<length;n++) begin
            while (!ready) @(negedge clk);
            if (n%11==3) @(negedge clk);
            octet=n[7:0];
            absorb=1;
            @(negedge clk);
            absorb=0;
        end
        while (!ready) @(negedge clk);
        finish=1;
        @(negedge clk);
        finish=0;
        $fwrite(fd,"%0d %0d ",shake128,length);
        for (integer n=0;n<400;n++) begin
            while (!valid) @(negedge clk);
            held=out;
            if (n%13==0) repeat (2) @(negedge clk);
            if (!valid || out!==held) $fatal(1,"unstable output");
            $fwrite(fd,"%02x",out);
            take=1;
            @(negedge clk);
            take=0;
        end
        $fwrite(fd,"\n");
    endtask

    initial begin
        fd=$fopen("build/lane-xof.txt","w");
        if (!fd) $fatal(1,"file");
        @(negedge clk);
        rst_n=1;
        for (integer mode=0;mode<2;mode++) begin
            shake128=mode[0];
            run(0);
            run(1);
            run(7);
            run(8);
            for (integer n=-1;n<=1;n++) run((shake128 ? 168 : 136)+n);
            run(shake128 ? 336 : 272);
            run(513);
            restart();
            finish=1;
            @(negedge clk);
            finish=0;
            repeat (222) @(negedge clk);
            if (ready || valid || dut.sponge === 0) $fatal(1,"expected active permutation");
            restart();
        end
        $fclose(fd);
        $finish;
    end
endmodule
`default_nettype wire
