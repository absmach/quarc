// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_persistent_kem;
    logic clk = 0, rst_n = 0, grant = 1, abort_op = 0, request = 0;
    logic [1:0] op = 0;
    logic rotate_i = 0;
    logic [31:0] owner = 17, saved_owner = 0;
    logic [63:0] epoch = 0, high_water = 0, expected_epoch = 0;
    logic occupied = 0, bank = 0, anchor_valid = 1, root_valid = 1;
    logic [255:0] root_key = 256'h000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f;
    logic anchor_ack = 0, anchor_error = 0;
    wire reserve_req, commit_req, commit_occupied, commit_bank;
    wire [31:0] commit_owner;
    wire [63:0] ticket;
    logic media_idle = 1, media_done = 0, media_error = 0;
    wire media_req, media_write, media_bank;
    wire [8:0] media_index;
    wire [127:0] media_wdata;
    logic [127:0] media_rdata = 0;
    logic [127:0] storage [0:1][0:272];
    wire ready, done, error, usable, entropy_ready, ct_ready, pk_valid, session_valid;
    wire [255:0] session0, session1;
    wire [31:0] pk_data;
    logic [8:0] pk_addr = 0;
    logic entropy_valid = 1, entropy_fail = 0, ct_valid = 0;
    logic [31:0] entropy_word = 370, ct_data = 0;
    logic [31:0] vector [0:871];
    integer cycles = 0, writes = 0, delivered = 0;
    logic hold_commit = 0;
    integer lie = 0; // anchor acknowledges but stores one field wrongly
    logic keep_occupied, keep_bank;
    logic [31:0] keep_owner;
    logic [63:0] keep_epoch, keep_high;
    quarc_persistent_kem dut (.*);
    always #5 clk = !clk;

    // Device-specific services survive controller power loss. All responses
    // are registered, and publication and reservation are separate writes.
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (cycles > 4000000) $fatal(1,"TIMEOUT phase %d record %d",dut.controller.phase,dut.controller.record.phase);
        if (entropy_valid && entropy_ready) entropy_word <= entropy_word + 1;
        anchor_ack <= (reserve_req || (commit_req && !hold_commit)) && !anchor_ack;
        if (reserve_req && anchor_ack) begin
            if (ticket != high_water+1) $fatal(1,"reservation");
            high_water <= ticket;
        end
        if (commit_req && anchor_ack) begin
            if (ticket !== high_water || epoch >= ticket || bank == commit_bank)
                $fatal(1,"publication");
            if (commit_occupied && (!dut.controller.populated || writes % 273 != 0))
                $fatal(1,"published incomplete key");
            occupied <= commit_occupied && lie != 4;
            saved_owner <= lie == 3 ? 99 : commit_owner;
            if (lie != 1) epoch <= ticket;
            if (lie != 2) bank <= commit_bank;
        end
        media_done <= 0;
        if (media_req && !media_done) begin
            media_done <= 1;
            if (media_write) begin
                if (bank == media_bank || media_index > 272) $fatal(1,"bad write");
                storage[media_bank][media_index] <= media_wdata;
                writes <= writes + 1;
            end else media_rdata <= storage[media_bank][media_index];
        end
        if (request && ready) delivered <= 0;
        if (dut.controller.restoring && dut.controller.load) delivered <= delivered + 1;
        if (!session_valid && {session0,session1} !== 0) $fatal(1,"session leak");
        if (!pk_valid && pk_data !== 0) $fatal(1,"public output before commit");
        if (rst_n && dut.controller.busy && (usable || pk_valid || session_valid))
            $fatal(1,"exposed pending key");
        if (rst_n && dut.controller.restore && dut.engine.start) $fatal(1,"restore started engine");
    end

    task automatic tick;
        @(negedge clk);
    endtask
    task automatic idle;
        while (ready !== 1) tick();
    endtask
    task automatic check_empty;
        idle();
        if (usable || dut.controller.populated || session_valid || pk_valid) $fatal(1,"volatile state");
        for (integer j=0;j<3808;j++)
            if ({dut.controller.slots.bank0.mem[j],dut.controller.slots.bank1.mem[j]} !== 64'b0)
                $fatal(1,"slot residue %d",j);
        for (integer j=0;j<272;j++)
            if (dut.controller.record.quarantine[j] !== 0) $fatal(1,"buffer residue %d",j);
    endtask
    task automatic power_cycle;
        rst_n = 0;
        tick();
        rst_n = 1;
        tick();
        check_empty();
    endtask
    task automatic launch(input logic [1:0] command);
        idle();
        op = command;
        request = 1;
        tick();
        request = 0;
    endtask
    task automatic result(input logic deny);
        while (!done && !error) tick();
        if ({done,error} !== {!deny,deny}) $fatal(1,"op %d expected denial %d",op,deny);
        tick();
        idle();
    endtask
    task automatic upload;
        for (integer i=0;i<272;i++) begin
            if (!ct_ready) $fatal(1,"ciphertext refused");
            ct_valid = 1;
            ct_data = vector[296+i];
            tick();
        end
        ct_valid = 0;
        if (ct_ready) $fatal(1,"overlong ciphertext");
    endtask
    initial begin
        $readmemh("kat/kem_private.mem",vector);
        repeat (4) tick();
        power_cycle();
        launch(0); result(1);
        rotate_i = 1;
        launch(1); result(1); // rotation cannot create the first key
        rotate_i = 0;
        hold_commit = 1;
        launch(1);
        wait (commit_req);
        repeat (12) begin
            tick();
            if (usable || pk_valid || done || occupied) $fatal(1,"early publication");
        end
        hold_commit = 0;
        result(0);
        if (epoch !== 1 || !occupied || writes != 273) $fatal(1,"generation");
        expected_epoch = epoch;
        for (integer i=0;i<296;i++) begin
            pk_addr = i[8:0];
            tick();
            if (!pk_valid || pk_data !== vector[i]) $fatal(1,"public key %d",i);
        end
        $display("Published ML-KEM key at cycle %d",cycles);
        rotate_i = 1;
        launch(1); result(1); // volatile slot still populated
        rotate_i = 0;
        power_cycle();
        launch(3); result(1);
        launch(1); result(1);
        owner = 18;
        launch(0); result(1);
        owner = 17;
        expected_epoch = 0;
        launch(0); result(1);
        expected_epoch = 1;
        storage[bank][272] = storage[bank][272] ^ 1;
        launch(0); result(1);
        if (delivered != 0) $fatal(1,"unauthenticated pair");
        check_empty();
        storage[bank][272] = storage[bank][272] ^ 1;
        launch(0);
        wait (delivered == 100);
        @(negedge clk);
        power_cycle();
        launch(0);
        wait (delivered == 544);
        @(negedge clk);
        grant = 0;
        tick();
        grant = 1;
        result(1);
        check_empty();
`ifdef VERILATOR // Icarus takes minutes for these
        // The anchor must keep matching for the whole restore.
        for (integer n=0;n<5;n++) begin
            launch(0);
            wait (delivered == 100);
            @(negedge clk);
            {keep_occupied,keep_bank,keep_owner,keep_epoch,keep_high} =
                {occupied,bank,saved_owner,epoch,high_water};
            case (n)
                0: saved_owner = 18;
                1: epoch = 0;
                2: bank = !bank;
                3: occupied = 0;
                default: high_water = 0;
            endcase
            tick();
            {occupied,bank,saved_owner,epoch,high_water} =
                {keep_occupied,keep_bank,keep_owner,keep_epoch,keep_high};
            result(1);
            check_empty();
        end
        // A loaded key is dropped when the anchor moves.
        for (integer n=0;n<2;n++) begin
            launch(0); result(0);
            {keep_bank,keep_owner} = {bank,saved_owner};
            if (n==0) saved_owner = 18; else bank = !bank;
            #1;
            if (ready) $fatal(1,"loaded key kept after anchor change %0d",n);
            tick();
            {bank,saved_owner} = {keep_bank,keep_owner};
            check_empty();
        end
`endif
        launch(0); result(0);
        if (delivered != 544 || !usable || pk_valid) $fatal(1,"restore");
        launch(3); result(1); // no ciphertext
        upload();
        launch(3); result(0);
        launch(3); result(1); // each ciphertext is used once
        upload();
        launch(3); result(0);
        if (!session_valid) $fatal(1,"no session");
        for (integer j=0;j<8;j++)
            if ((session0[j*32+:32]^session1[j*32+:32]) !== vector[568+j])
                $fatal(1,"session mismatch %d",j);
        $display("Verified ML-KEM session after recovery at cycle %d",cycles);
        grant = 0;
        #1;
        if (session_valid || {session0,session1} !== 0) $fatal(1,"grant isolation");
        tick();
        grant = 1;
        check_empty();
        // Revoke only rotation authority at the final publication boundary.
        hold_commit = 1;
        rotate_i = 1;
        launch(1);
        wait (commit_req);
        @(negedge clk);
        rotate_i = 0;
        #1;
        if (commit_req || pk_valid || usable) $fatal(1,"late rotation grant loss");
        tick();
        hold_commit = 0;
        result(1);
        check_empty();
        if (!occupied || epoch != 1 || high_water != 2 || writes != 546)
            $fatal(1,"aborted rotation changed active key");
        launch(0); result(0);
        launch(2); result(0);
        if (occupied || epoch !== 3 || saved_owner != 0) $fatal(1,"retirement");
        expected_epoch = 3;
        power_cycle();
        launch(0); result(1);
        // Lose power with a complete candidate already in the volatile
        // enforcer, but without permission to advance the durable anchor.
        hold_commit = 1;
        launch(1);
        wait (commit_req);
        @(negedge clk);
        if (!dut.controller.populated || usable || pk_valid || done || writes != 819)
            $fatal(1,"candidate state before power cut");
        power_cycle();
        if (occupied || epoch != 3 || high_water != 4)
            $fatal(1,"unpublished candidate became active");
        launch(0); result(1);
        hold_commit = 0;
`ifdef VERILATOR
        for (integer n=1;n<5;n++) begin
            lie = n;
            expected_epoch = epoch;
            writes = 0;
            launch(1); result(1);
            if (usable || pk_valid) $fatal(1,"key released on bad anchor state %0d",n);
            lie = 0;
            occupied = 0;
            saved_owner = 0;
            power_cycle();
        end
`endif
        $display("PASS persistent ML-KEM generation, authenticated recovery, decapsulation and retirement");
        $finish;
    end
endmodule
`default_nettype wire
