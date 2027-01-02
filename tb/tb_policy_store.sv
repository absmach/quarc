`timescale 1ns/1ps
`default_nettype none
module tb_policy_store;
    logic clk=0, rst_n=0, advance=0, confirm=0, torn=0, drop_select=0;
    logic [1:0] target=0;
    logic [31:0] verified_version=0;
    logic [67:0] bank0, bank1;
    logic [1:0] selector;
    wire [1:0] bank_we, selector_data, state;
    wire [67:0] bank_data;
    wire [31:0] version_floor;
    wire ready, fault, done, denied, selector_we;
    policy_store dut (.program_ack(1'b1), .*);
    always #5 clk = !clk;
    // Storage domain has no connection to controller reset.
    always @(posedge clk) begin
        if (bank_we[0]) bank0 <= torn ? {bank_data[67:32],32'b0} : bank_data;
        if (bank_we[1]) bank1 <= torn ? {bank_data[67:32],32'b0} : bank_data;
        if (selector_we && !drop_select) selector <= selector_data;
        if (!ready && {state,version_floor} !== '1) $fatal(1,"FAIL: unguarded recovery");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic expect_policy(input logic [1:0] lc, input logic [31:0] minimum);
        if ({ready,fault,state,version_floor} !== {2'b10,lc,minimum})
            $fatal(1,"FAIL: policy %b %b %d %d",ready,fault,state,version_floor);
    endtask
    task automatic restart;
        rst_n=0; advance=0; confirm=0; tick();
        rst_n=1; tick();
    endtask
    task automatic factory;
        rst_n=0;
        bank0={~34'd1,34'd1}; bank1=0; selector=2'b10;
        restart();
        expect_policy(0,1);
    endtask
    task automatic request(input logic a,c,input logic [1:0] dest,input logic [31:0] ver);
        advance=a; confirm=c; target=dest; verified_version=ver;
        tick();
        advance=0; confirm=0; target=0; verified_version=0;
    endtask
    task automatic commit_policy(input logic a,input logic [1:0] dest,input logic [31:0] ver);
        request(a,!a,dest,ver);
        repeat(4) tick();
        if ({done,denied} !== 2'b10) $fatal(1,"FAIL: no commit");
        expect_policy(dest,ver);
    endtask
    task automatic expect_halt;
        repeat(3) begin
            tick();
            if ({fault,ready,done,bank_we,selector_we} !== 6'b100000)
                $fatal(1,"FAIL: storage fault ignored");
        end
    endtask
    task automatic expect_revocation;
        // Observe the combinational response before the next rising edge.
        #1;
        if ({ready,bank_we,selector_we} !== 4'b0 || {state,version_floor} !== '1)
            $fatal(1,"FAIL: delayed policy revocation");
        expect_halt();
    endtask
    initial begin
        for (int i=0; i<2; i++) begin
            factory();
            if (i != 0) commit_policy(1,1,1);
            // Even a well-formed replacement cannot override the recovered policy.
            if (i != 0) bank1 = {~34'd2,34'd2};
            else bank0 = {~34'd2,34'd2};
            expect_revocation();
            factory();
            if (i != 0) commit_policy(1,1,1);
            if (i != 0) bank1[67] = !bank1[67];
            else bank0[67] = !bank0[67];
            expect_revocation();
        end
        for (int i=0; i<3; i++) begin
            factory();
            bank1 = bank0;
            tick();
            expect_policy(0,1);
            // Reject invalid encodings and a switch to an identical record.
            selector = i == 0 ? 2'b00 : i == 1 ? 2'b11 : 2'b01;
            expect_revocation();
        end
        // Reset before programming, during validation, before and after
        // publishing, and after the acknowledgement. Exercise both banks.
        for (int i=0; i<=4; i++) begin
            factory();
            commit_policy(1,1,1);
            request(0,1,0,42);
            repeat(i) tick();
            restart();
            expect_policy(1,i>=3 ? 42 : 1);
            if (i<3) commit_policy(0,1,42);
            request(1,0,2,0);
            repeat(i) tick();
            restart();
            expect_policy(i>=3 ? 2 : 1,42);
        end
        request(1,0,0,0);
        if (!denied) $fatal(1,"FAIL: lifecycle downgrade");
        request(0,1,0,41);
        if (!denied) $fatal(1,"FAIL: version downgrade");
        request(1,1,3,43);
        if (!denied) $fatal(1,"FAIL: concurrent requests");
        request(0,1,0,42);
        if (!done || bank_we || selector_we) $fatal(1,"FAIL: unchanged floor");
        torn=1;
        request(0,1,0,43);
        repeat(2) tick();
        expect_halt();
        torn=0;
        restart();
        expect_policy(2,42);
        drop_select=1;
        request(1,0,3,0);
        repeat(4) begin
            tick();
            if (done) $fatal(1,"FAIL: lost selector write reported as done");
        end
        expect_halt();
        drop_select=0;
        restart();
        expect_policy(2,42);
        commit_policy(1,3,42);
        restart();
        expect_policy(3,42);
        if (selector[0]) bank1[0]=!bank1[0];
        else bank0[0]=!bank0[0];
        restart();
        expect_halt();
        factory();
        selector=0;
        restart();
        expect_halt();
        selector=2'b10; bank0=0;
        restart();
        expect_halt();
        $display("PASS: policy recovery, torn writes, monotonic updates and storage faults");
        $finish;
    end
    initial #10000 $fatal(1,"TIMEOUT");
endmodule
`default_nettype wire
