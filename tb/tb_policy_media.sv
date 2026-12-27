// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_policy_media;
    logic clk=0, cold=0, rst=1, abort_req=0, factory=1, init=0;
    logic access=1, permit=1, fault=0, direct=0, wr=0;
    logic [2:0] addr=0;
    logic [31:0] wd=0;
    logic [1:0] bank_we=0;
    logic publish=0;
    wire idle, done, error, start, prog, ready, initialized, failed;
    wire f_req,f_wr,r_req,r_wr,valid,bad,ack;
    wire [2:0] index,fa,ra;
    wire [31:0] rd,fw,rw;
    wire [41:0] code;
    wire [67:0] bank0,bank1;
    wire [1:0] sel;
    localparam logic [33:0] First={2'd0,32'd7}, Next={2'd0,32'd9};
    always #20 clk=!clk;

    quarc_policy_init writer (
        .clk_i(clk),.cold_ni(cold),.rst_ni(rst && factory),.abort_i(abort_req),
        .factory_grant_i(factory),.eligible_i(factory),.isolated_i(factory),
        .start_i(init),.floor_i(32'd7),.ready_o(ready),.done_o(initialized),
        .fault_o(failed),.req_o(f_req),.write_o(f_wr),.addr_o(fa),.wdata_o(fw),
        .idle_i(idle),.complete_i(done),.error_i(error),.rdata_i(rd)
    );
    quarc_policy_nvm reader (
        .clk_i(clk),.cold_ni(cold),.rst_ni(rst && !factory),.abort_i(abort_req),
        .storage_valid_o(valid),.storage_error_o(bad),.program_ack_o(ack),
        .bank0_o(bank0),.bank1_o(bank1),.selector_o(sel),.bank_we_i(bank_we),
        .selector_data_i(2'd1),.selector_we_i(publish),.bank_data_i({~Next,Next}),
        .req_o(r_req),.write_o(r_wr),.addr_o(ra),.wdata_o(rw),
        .idle_i(idle),.done_i(done),.error_i(error),.rdata_i(rd)
    );

    // Retained medium with delayed durable completion, independent of resets.
    logic [41:0] mem[0:6], result=0, pending, saved;
    logic [2:0] target;
    logic programming, complete=0;
    integer delay_count=0, writes=0;
    quarc_policy_media dut (
        .clk_i(clk),.cold_ni(cold),.rst_ni(rst),.abort_i(abort_req),
        .req_i(direct || (factory ? f_req : r_req)),
        .write_i(direct ? wr : factory ? f_wr : r_wr),
        .addr_i(direct ? addr : factory ? fa : ra),
        .wdata_i(direct ? wd : factory ? fw : rw),
        .idle_o(idle),.done_o(done),.error_o(error),.rdata_o(rd),
        .access_i(access),.program_i(permit),.start_o(start),.program_o(prog),
        .index_o(index),.code_o(code),.quiet_i(delay_count==0 && !complete),
        .complete_i(complete),.fault_i(fault),.code_i(result)
    );
    always @(posedge clk) begin
        complete <= 0;
        if (start) begin
            if (delay_count!=0 || complete || index==7) $fatal(1,"duplicate command");
            delay_count <= 3;
            programming <= prog;
            pending <= code;
            target <= index;
        end else if (delay_count!=0) begin
            delay_count <= delay_count-1;
            if (delay_count==1) begin
                if (programming) begin
                    mem[target] <= pending;
                    writes <= writes+1;
                end
                result <= mem[target];
                complete <= 1;
            end
        end
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic reboot;
        cold=0; tick(); cold=1; tick();
    endtask
    task automatic load(input logic [1:0] expected);
        reboot();
        while (!valid && !bad) tick();
        if (bad || sel!==expected || (sel==2 ? bank0!=={~First,First} :
            bank1!=={~Next,Next})) $fatal(1,"restore");
    endtask
    task automatic reject;
        reboot();
        while (!error && !done) tick();
        if (done || rd!==0) $fatal(1,"invalid completion");
        repeat(2) tick();
        if (!error || idle || start || done) $fatal(1,"fault not sticky");
    endtask
    initial begin
        for (int i=0;i<7;i++) mem[i]='1;
        reboot();
        while (!ready) tick();
        init=1; tick(); init=0;
        while (!initialized && !failed) tick();
        if (failed || writes!=4) $fatal(1,"factory");
        if (mem[6]!==42'h22e00000002 || mem[0]!==42'h00800000007)
            $fatal(1,"factory media format");
        factory=0;
        load(2);
        // Interrupt an inactive program. The accepted word still lands.
        bank_we=2;
        while (!prog) tick();
        tick(); abort_req=1; bank_we=0; tick(); abort_req=0;
        while (!valid && !bad) tick();
        if (bad || sel!==2 || writes!=5) $fatal(1,"abort drain");
        bank_we=2;
        while (!ack) tick();
        tick(); bank_we=0; publish=1;
        while (!prog) tick();
        if (index!==6) $fatal(1,"selector");
        tick(); publish=0;
        load(1);
        if (writes!=9 || mem[6]!==42'h21e00000001) $fatal(1,"selector drain");

        // Force one direct command per reset to exercise the media boundary.
        direct=1; addr=6; saved=mem[6];
        for (int i=0;i<42;i++) begin
            mem[6]=saved ^ (42'd1<<i);
            reject();
            for (int j=i+1;j<42;j++) begin
                mem[6]=saved ^ (42'd1<<i) ^ (42'd1<<j);
                reject();
            end
        end
        mem[6]=mem[3]; reject();
        mem[6]=saved;
        addr=7; reject();
        addr=6; wr=1; wd=3; reject();
        wd=2; permit=0; reject();
        permit=1; access=0; reject();
        access=1; fault=1; reject();
        fault=0; wr=0;
        reboot(); tick(); addr=3; tick();
        if (!error) $fatal(1,"changed request");
        direct=0; rst=0; tick(); rst=1;
        while (!valid && !bad) tick();
        if (bad || sel!==1 || writes!=9) $fatal(1,"warm recovery");
        $display("PASS: policy media initialization, interrupt recovery, permissions and 903 corruptions");
        $finish;
    end
    initial #2000000 $fatal(1,"timeout");
endmodule
`default_nettype wire
