// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_rot_managed;
    logic clk=0, cold=0, rst=1, abort_req=0;
    logic factory=1, grant=1, eligible=1, isolated=1, init_start=0;
    logic idle=0, done=0, error=0;
    logic [31:0] mem[0:6], rd=0, id=1, version=9;
    logic start=0, verdict=0, health=0, commit_req=0;
    wire init_ready, init_done, fault, req, wr, rom, app, debug_en;
    wire ready, verify, trial, healthy, confirmed, wipe;
    wire [31:0] wd, minimum;
    wire [2:0] addr;
    wire [1:0] lc;
    wire [3:0] failure;
    always #5 clk=!clk;
    quarc_rot_managed dut (
        .clk_i(clk), .cold_ni(cold), .rst_ni(rst), .abort_i(abort_req),
        .factory_i(factory), .factory_grant_i(grant), .eligible_i(eligible),
        .isolated_i(isolated), .init_start_i(init_start), .init_floor_i(32'd7),
        .init_ready_o(init_ready), .init_done_o(init_done), .fault_o(fault),
        .req_o(req), .write_o(wr), .addr_o(addr), .wdata_o(wd),
        .idle_i(idle), .done_i(done), .error_i(error), .rdata_i(rd),
        .trust_valid_i(1'b1), .pmp_locked_i(1'b1), .ram_locked_i(1'b1),
        .wipe_done_i(1'b0), .wipe_req_o(wipe), .debug_enable_o(debug_en),
        .rom_enable_o(rom), .app_enable_o(app), .start_ready_o(ready),
        .verify_ready_o(verify), .trial_o(trial), .healthy_o(healthy),
        .confirmed_o(confirmed), .start_i(start), .attempt_i(id),
        .source_i(2'd0), .image_i(256'd1), .verdict_valid_i(verdict),
        .signature_ok_i(1'b1), .key_allowed_i(1'b1), .verdict_attempt_i(id),
        .verdict_source_i(2'd0), .verdict_image_i(256'd1), .version_i(version),
        .health_valid_i(health), .health_ok_i(1'b1), .health_attempt_i(id),
        .commit_i(commit_req), .commit_attempt_i(id), .recovery_ok_i(1'b1),
        .recovery_version_i(version), .lifecycle_o(lc), .floor_o(minimum),
        .failure_o(failure)
    );

    always @(posedge clk) if (cold) begin
        if (debug_en !== 0 || ((factory || fault || req) && {app,rom} !== 0))
            $fatal(1,"execution isolation");
        if (!factory && (init_ready || init_done)) $fatal(1,"factory visibility");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic boot(input logic mode);
        cold=0; factory=mode; idle=0; tick();
        cold=1; done=1; repeat(2) tick();
        if (req || init_ready) $fatal(1,"stale reply");
        done=0; idle=1; tick();
    endtask
    task automatic transfer(input logic write, input integer a);
        while (!req) tick();
        repeat(2) begin
            tick();
            if ({req,wr,addr} !== {1'b1,write,a[2:0]}) $fatal(1,"word %d",a);
        end
        if (write) mem[a]=wd; else rd=mem[a];
        done=1; tick(); done=0; #1;
    endtask
    task automatic initialize;
        boot(1);
        if (!init_ready) $fatal(1,"init ready");
        init_start=1; tick(); init_start=0; #1;
        for (int i=0;i<7;i++) transfer(0,i);
    endtask
    task automatic load;
        boot(0);
        transfer(0,6);
        for (int i=0;i<3;i++) transfer(0,(mem[6]==2 ? 0 : 3)+i);
        repeat(5) tick();
    endtask
    task automatic blocked;
        #1;
        if ({fault,req,wr,app,rom,init_ready,init_done} !== 7'b1000000)
            $fatal(1,"expected isolation");
    endtask
    localparam logic [33:0] Manufacturing={2'd0,32'd7}, Locked={2'd2,32'd7};
    initial begin
        for (int i=0;i<7;i++) mem[i]='1;
        eligible=0; boot(1); blocked(); eligible=1; tick(); blocked();
        initialize(); transfer(1,0);
        grant=0; blocked(); tick(); grant=1; tick(); blocked();
        abort_req=1; tick(); abort_req=0; tick(); blocked();
        initialize(); // Resume after the first durable word.
        transfer(1,1); transfer(1,2);
        for (int i=0;i<3;i++) transfer(0,i);
        transfer(1,6); transfer(0,6);
        if (!init_done || mem[6]!==2 ||
            {mem[2],mem[1],mem[0]} !== {28'd0,~Manufacturing,Manufacturing})
            $fatal(1,"factory publication");
        factory=0; blocked(); tick(); blocked();
        load();
        if (failure!==2 || app || rom || ready) $fatal(1,"manufacturing boot");
        // A separate authorized lifecycle process supplies a Locked device.
        cold=0; tick();
        {mem[2],mem[1],mem[0]}={28'd0,~Locked,Locked};
        load();
        if (!ready || minimum!==7 || lc!==2) $fatal(1,"locked policy");
        start=1; tick(); start=0;
        if (!verify) $fatal(1,"verifier");
        verdict=1; tick(); verdict=0;
        if (!trial || !app) $fatal(1,"trial");
        health=1; tick(); health=0;
        if (!healthy) $fatal(1,"health");
        commit_req=1; tick(); commit_req=0;
        for (int i=3;i<6;i++) transfer(1,i);
        for (int i=3;i<6;i++) transfer(0,i);
        transfer(1,6); transfer(0,6); repeat(5) tick();
        if (!confirmed || !app || minimum!==9) $fatal(1,"confirmation");
        factory=1; blocked(); tick(); factory=0; tick(); blocked();
        rst=0; tick(); rst=1; tick(); blocked();
        load();
        if (!ready || minimum!==9) $fatal(1,"cold recovery");
        version=8; start=1; tick(); start=0; verdict=1; tick(); verdict=0; tick();
        if (failure!==6 || app) $fatal(1,"rollback");
        load(); init_start=1; blocked(); tick(); init_start=0; tick(); blocked();
        boot(0); error=1; blocked(); tick(); error=0; tick(); blocked();
`ifdef ROT_MAPPED
        version=9;
`define CHECK_LOCKED_BIT(N, WRONG) \
        load(); start=1; tick(); start=0; verdict=1; tick(); verdict=0; \
        if (app !== 1 || lc !== 2) $fatal(1,"mapped trial"); \
        force dut.\u_policy.u_lifecycle.code[N] = WRONG; \
        #1; if ({app,rom,wipe,wr} !== 4'b0010) $fatal(1,"mapped lifecycle bit %d",N); \
        tick(); release dut.\u_policy.u_lifecycle.code[N] ; \
        tick(); if ({app,rom,wipe,wr} !== 4'b0010) $fatal(1,"lost lifecycle fault");
        `CHECK_LOCKED_BIT(0,0)
        `CHECK_LOCKED_BIT(1,1)
        `CHECK_LOCKED_BIT(2,0)
        `CHECK_LOCKED_BIT(3,1)
        `CHECK_LOCKED_BIT(4,0)
        `CHECK_LOCKED_BIT(5,1)
        `CHECK_LOCKED_BIT(6,0)
        `CHECK_LOCKED_BIT(7,1)
`undef CHECK_LOCKED_BIT
        $display("PASS: eight managed lifecycle fault checks");
`endif
        $display("PASS: managed RoT factory isolation, interrupted init, cold restore and rollback");
        $finish;
    end
    initial #100000 $fatal(1,"timeout");
endmodule
`default_nettype wire
