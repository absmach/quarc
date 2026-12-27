// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_policy_nvm;
    logic clk=0, cold_n=0, rst_n=0, abort_req=0;
    always #5 clk=!clk;
    logic idle=0, done=0, error=0;
    logic [31:0] rd=0, mem[0:6];
    wire req, wr, valid, fault, ack, sel_we;
    wire [31:0] wd, minimum;
    wire [2:0] addr;
    wire [67:0] bank0, bank1, data;
    wire [1:0] sel, next_sel, we;
    logic start=0, verdict=0, health=0, commit_req=0;
    logic [31:0] version=0, id=0;
    wire ready, app, rom, confirmed, trial, healthy, verifying;
    wire [3:0] failure;

    quarc_policy_nvm #(.TimeoutBits(4)) adapter (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(rst_n), .abort_i(abort_req),
        .storage_valid_o(valid), .storage_error_o(fault), .program_ack_o(ack),
        .bank0_o(bank0), .bank1_o(bank1), .selector_o(sel),
        .bank_we_i(we), .bank_data_i(data), .selector_we_i(sel_we),
        .selector_data_i(next_sel), .req_o(req), .write_o(wr), .addr_o(addr),
        .wdata_o(wd), .idle_i(idle), .done_i(done), .error_i(error), .rdata_i(rd)
    );
    quarc_rot_v1 rot (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(rst_n), .abort_i(abort_req),
        .storage_valid_i(valid), .storage_error_i(fault), .program_ack_i(ack),
        .bank0_i(bank0), .bank1_i(bank1), .selector_i(sel),
        .bank_we_o(we), .bank_data_o(data), .selector_we_o(sel_we),
        .selector_data_o(next_sel), .trust_valid_i(1'b1), .pmp_locked_i(1'b1),
        .ram_locked_i(1'b1), .wipe_done_i(1'b0), .start_ready_o(ready),
        .app_enable_o(app), .rom_enable_o(rom), .confirmed_o(confirmed),
        .trial_o(trial), .healthy_o(healthy), .verify_ready_o(verifying),
        .start_i(start), .attempt_i(id), .source_i(2'd0), .image_i(256'd1),
        .verdict_valid_i(verdict), .signature_ok_i(1'b1), .key_allowed_i(1'b1),
        .verdict_attempt_i(id), .verdict_source_i(2'd0), .verdict_image_i(256'd1),
        .version_i(version), .health_valid_i(health), .health_ok_i(1'b1),
        .health_attempt_i(id), .commit_i(commit_req), .commit_attempt_i(id),
        .recovery_ok_i(1'b1), .recovery_version_i(version),
        .floor_o(minimum), .failure_o(failure), .wipe_req_o(), .debug_enable_o(), .lifecycle_o()
    );
    always @(posedge clk) begin
        if ((!valid || fault || req) && (app || rom || confirmed))
            $fatal(1,"execution during storage access");
        if (wr && addr != 6 && (addr < 3) == (mem[6] == 2))
            $fatal(1,"active bank write");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic transfer(input logic write, input integer a);
        logic [31:0] held;
        while (!req) tick();
        held=wd;
        repeat (2) begin
            tick();
            if ({req,wr,addr,wd} !== {1'b1,write,a[2:0],held})
                $fatal(1,"transfer mismatch at word %0d",a);
        end
        if (write) mem[a]=wd;
        else rd=mem[a];
        done=1; tick(); done=0;
    endtask
    task automatic reset_adapter;
        cold_n=0; rst_n=0; idle=0; tick();
        cold_n=1; rst_n=1;
        done=1; tick(); done=0; tick(); // stale response drains here
        if (req || valid || fault) $fatal(1,"stale response accepted");
        idle=1; tick(); idle=0;
    endtask
    task automatic recover(input integer expected);
        integer base;
        reset_adapter();
        transfer(0,6);
        base=mem[6]==2 ? 0 : 3;
        for (integer i=0;i<3;i++) transfer(0,base+i);
        repeat (5) tick();
        if (!ready || minimum !== expected || !rom || failure != 0)
            $fatal(1,"recovery expected %0d got %0d",expected,minimum);
    endtask
    task automatic seed(input integer bank);
        logic [33:0] record;
        record={2'd2,32'd7};
        for (integer i=0;i<6;i++) mem[i]='1;
        mem[6]=bank==0 ? 2 : 1;
        {mem[bank*3+2],mem[bank*3+1],mem[bank*3]}={28'b0,~record,record};
    endtask
    task automatic submit(input integer v);
        version=v; id=id+1; start=1; tick(); start=0;
        if (!verifying) $fatal(1,"verification");
        verdict=1; tick(); verdict=0;
    endtask
    task automatic publish(input integer v);
        submit(v);
        if (!trial) $fatal(1,"trial");
        health=1; tick(); health=0;
        if (!healthy) $fatal(1,"health");
        commit_req=1; tick(); commit_req=0;
    endtask
    task automatic expect_fault;
        repeat (3) tick();
        if (!fault || valid || ack || req || failure!=1 || app || rom)
            $fatal(1,"expected sticky storage fault");
    endtask
    initial begin
        // Interrupt before, between and after the eight word transactions.
        for (integer b=0;b<2;b++) begin
            for (integer cut=0;cut<=8;cut++) begin
                seed(b); recover(7); publish(9);
                for (integer n=0;n<cut;n++)
                    transfer(n<3 || n==6,n<6 ? (1-b)*3+n%3 : 6);
                if (cut==8) begin
                    repeat (5) tick();
                    if (!confirmed || minimum!=9) $fatal(1,"publication");
                end
                recover(cut>=7 ? 9 : 7);
            end
        end
        submit(8); tick();
        if (failure!=6 || app) $fatal(1,"rollback");
        recover(9); publish(9); repeat (5) tick();
        if (!confirmed || req) $fatal(1,"same version should avoid writes");

        // A torn inactive word is irrelevant even if the old bank is valid.
        seed(1); recover(7); publish(9);
        while (!wr) tick();
        mem[0]={16'hdead,wd[15:0]};
        recover(7);
        // A backend reporting completion without changing the selector
        // cannot cause a successful publication.
        publish(9);
        for (integer n=0;n<6;n++) transfer(n<3,n%3);
        while (!wr) tick();
        if (addr!=6) $fatal(1,"missing selector program");
        done=1; tick(); done=0;
        transfer(0,6); expect_fault(); recover(7);

        seed(0); recover(7); publish(9);
        for (integer j=3;j<6;j++) transfer(1,j);
        mem[3]=0; transfer(0,3); expect_fault(); recover(7);
        publish(9);
        for (integer j=0;j<6;j++) transfer(j<3,3+j%3);
        while (!wr) tick();
        mem[6]=wd; // selector became durable, but acknowledgement was lost
        abort_req=1; tick(); abort_req=0; recover(9);

        seed(1); mem[4]=~mem[4]; reset_adapter(); transfer(0,6);
        for (integer j=3;j<6;j++) transfer(0,j);
        expect_fault();
        mem[6]=0; reset_adapter(); transfer(0,6); expect_fault();
        seed(0); reset_adapter(); error=1; tick(); error=0; expect_fault();
        reset_adapter(); repeat (17) tick(); expect_fault();
        recover(7); done=1; tick(); done=0; expect_fault();
        $display("PASS: RoT NVM recovery, both bank directions, lost ack, corruption, timeout and rollback");
        $finish;
    end
    initial #100000 $fatal(1,"timeout");
endmodule
`default_nettype wire
