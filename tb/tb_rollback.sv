`timescale 1ns/1ps
`default_nettype none
module tb_rollback;
    logic clk=0, rst_n=0, bus_req=0, bus_we=0;
    logic [7:0] bus_addr=0;
    logic verdict=0, image_verified=0, confirm=0;
    logic [31:0] image_version=0;
    wire [31:0] counter, bus_rdata;
    wire bus_ack, bus_err, boot_allowed, confirmed, rejected;
    rollback dut (.cold_n(1'b1),.*);
    always #5 clk = !clk;
    task automatic check(input logic [31:0] minimum, input logic [2:0] status);
        begin
            @(negedge clk);
            if (counter !== minimum || {boot_allowed, confirmed, rejected} !== status)
                $fatal(1,"FAIL: floor %h, status %b",counter,{boot_allowed,confirmed,rejected});
        end
    endtask
    task automatic restart(input logic [31:0] minimum);
        begin
            rst_n=0;
            check(minimum,0);
            rst_n=1;
            verdict=0; confirm=0;
            check(minimum,0);
        end
    endtask
    initial begin
        restart(0);
        image_version=12; verdict=1; confirm=1;
        check(0,3'b001); // no signature verdict
        image_verified=1;
        check(0,3'b001); // rejection sticks
        restart(0);
        verdict=1; confirm=1;
        check(0,3'b100); // confirmation cannot precede trial
        verdict=0;
        check(0,3'b100); // held confirmation is stale
        restart(0); // interrupted trial
        verdict=1;
        check(0,3'b100);
        verdict=0; image_version=99; confirm=1;
        check(12,3'b110); // version locked to the verified image
        restart(12);
        image_version=11; verdict=1;
        check(12,3'b001);
        restart(12);
        image_version=12; verdict=1;
        check(12,3'b100);
        image_version=13; confirm=1;
        check(12,3'b001); // second verdict cannot replace trial
        restart(12);
        bus_req=1; bus_we=1;
        check(12,0);
        if ({bus_ack,bus_err,bus_rdata} !== {2'b11,32'b0}) $fatal(1,"FAIL: MMIO write");
        bus_we=0;
        check(12,0);
        if ({bus_ack,bus_err,bus_rdata} !== {2'b10,32'd12}) $fatal(1,"FAIL: counter read");
        bus_addr=8;
        check(12,0);
        if ({bus_ack,bus_err,bus_rdata} !== {2'b11,32'b0}) $fatal(1,"FAIL: invalid offset");
        bus_req=0;
        image_version='1; verdict=1;
        check(12,3'b100);
        verdict=0; confirm=1;
        check('1,3'b110);
        restart('1);
        image_version=0; verdict=1;
        check('1,3'b001);
        $display("PASS: verified version, confirmation, warm reset, rejection and maximum version");
        $finish;
    end
endmodule
`default_nettype wire
