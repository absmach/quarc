// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_policy_init;
    logic clk=0, reset_n=0, grant=1, eligible=1, isolated=1, start=0;
    logic idle=0, complete=0, error=0, abort_req=0;
    logic [31:0] floor=7, rd=0, mem[0:6];
    wire req, wr, ready, done, fault;
    wire [2:0] addr;
    wire [31:0] wd;
    always #5 clk=!clk;
    quarc_policy_init #(.MinimumVersion(3), .TimeoutBits(4)) init_policy (
        .clk_i(clk), .cold_ni(reset_n), .rst_ni(reset_n), .abort_i(abort_req),
        .factory_grant_i(grant), .eligible_i(eligible), .isolated_i(isolated),
        .floor_i(floor), .start_i(start), .ready_o(ready), .done_o(done),
        .fault_o(fault), .req_o(req), .write_o(wr), .addr_o(addr), .wdata_o(wd),
        .idle_i(idle), .complete_i(complete), .error_i(error), .rdata_i(rd)
    );

    // Independent recovery after the factory owner has relinquished the port.
    logic run=0;
    wire valid, storage_error, ack, selector_we, read_req, run_write, loaded, bad;
    wire [2:0] read_addr;
    wire [67:0] b0,b1,record;
    wire [1:0] sel, next_sel, we, lc;
    wire [31:0] recovered;
    quarc_policy_nvm reader (
        .clk_i(clk), .cold_ni(run), .rst_ni(run), .abort_i(1'b0),
        .storage_valid_o(valid), .storage_error_o(storage_error), .program_ack_o(ack),
        .bank0_o(b0), .bank1_o(b1), .selector_o(sel), .bank_we_i(we),
        .selector_data_i(next_sel), .selector_we_i(selector_we), .bank_data_i(record),
        .req_o(read_req), .write_o(run_write), .addr_o(read_addr), .wdata_o(),
        .idle_i(1'b1), .done_i(read_req), .error_i(1'b0), .rdata_i(mem[read_addr])
    );
    policy_store #(.MinimumVersion(3)) store (
        .clk(clk), .rst_n(run && valid), .advance(1'b0), .confirm(1'b0),
        .target(2'b0), .verified_version(32'b0), .ready(loaded), .fault(bad),
        .done(), .denied(), .state(lc), .version_floor(recovered),
        .program_ack(ack), .bank0(b0), .bank1(b1), .selector(sel),
        .bank_we(we), .selector_data(next_sel), .selector_we(selector_we), .bank_data(record)
    );

    task automatic tick;
        @(negedge clk);
    endtask
    task automatic erase_model;
        for (integer i=0;i<7;i++) mem[i]='1;
    endtask
    task automatic launch;
        reset_n=0; idle=0; tick();
        reset_n=1; complete=1; tick(); complete=0;
        if (req || fault || ready) $fatal(1,"stale reply");
        idle=1; tick();
        if (!ready) $fatal(1,"factory not ready");
        start=1; tick(); start=0; idle=0; #1;
    endtask
    task automatic word_op(input logic write, input integer a);
        logic [31:0] held;
        held=wd;
        repeat(2) begin
            tick();
            if ({req,wr,addr,wd} !== {1'b1,write,a[2:0],held})
                $fatal(1,"unexpected transfer at %0d",a);
        end
        if (write) mem[a]=wd;
        else rd=mem[a];
        complete=1; tick(); complete=0; #1;
    endtask
    task automatic scan;
        for (integer i=0;i<7;i++) word_op(0,i);
    endtask
    task automatic finish_job(input integer prefix);
        for (integer i=prefix;i<3;i++) word_op(1,i);
        for (integer i=0;i<3;i++) word_op(0,i);
        word_op(1,6); word_op(0,6);
        if (!done || fault || req) $fatal(1,"factory completion");
        tick();
        if (ready || done || req) $fatal(1,"factory reopened");
    endtask
    task automatic recover;
        reset_n=0; tick(); run=1;
        repeat(8) begin
            tick();
            if (wr || run_write || storage_error || bad) $fatal(1,"handoff");
        end
        if ({loaded,lc,recovered} !== {1'b1,2'b00,32'd7}) $fatal(1,"recovered policy");
        run=0; tick();
    endtask
    task automatic expect_fault;
        repeat(2) tick();
        if (!fault || req || ready || done) $fatal(1,"expected quarantine");
    endtask
    initial begin
        for (integer cut=0;cut<=3;cut++) begin
            erase_model(); launch(); scan();
            for (integer n=0;n<cut;n++) word_op(1,n);
            launch(); scan(); finish_job(cut); recover();
        end
        // Every existing selector, including the correct one, closes this path.
        launch(); scan(); expect_fault();
        erase_model(); launch(); scan();
        for (integer j=0;j<6;j++) word_op(j<3,j%3);
        if (!wr || addr!=6) $fatal(1,"expected selector");
        mem[6]=wd; // power cut after durable selection but before acknowledgement
        recover(); launch(); scan(); expect_fault();
        erase_model(); mem[1]=0; launch(); word_op(0,0); word_op(0,1); expect_fault();
        erase_model(); mem[3]=0; launch();
        for (integer j=0;j<=3;j++) word_op(0,j);
        expect_fault();
        erase_model(); launch(); scan(); word_op(1,0); floor=8;
        expect_fault(); launch(); word_op(0,0); expect_fault(); floor=7;
        erase_model(); launch(); scan();
        for (integer j=0;j<3;j++) word_op(1,j);
        mem[0]=6; word_op(0,0); expect_fault();
        erase_model(); launch(); scan(); grant=0; #1;
        if (wr || req) $fatal(1,"withdrawn grant");
        expect_fault(); grant=1;
        launch(); scan(); isolated=0; expect_fault(); isolated=1;
        launch(); scan(); eligible=0; expect_fault(); eligible=1;
        launch(); scan(); abort_req=1; #1;
        if (wr || req) $fatal(1,"abort");
        tick(); abort_req=0;
        launch(); error=1; tick(); error=0; expect_fault();
        launch(); repeat(17) tick(); expect_fault();
        reset_n=0; tick(); reset_n=1; idle=1; floor=2; tick();
        if (ready) $fatal(1,"low floor");
        floor='1; tick();
        if (ready) $fatal(1,"erased floor");
        $display("PASS: factory policy initialization, exact resume, grant loss, quarantine and cold recovery");
        $finish;
    end
    initial #100000 $fatal(1,"timeout");
endmodule
`default_nettype wire
