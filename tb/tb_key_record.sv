// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_key_record;
    logic clk = 0, rst_n = 0, grant = 1, abort_op = 0, request = 0, publish = 0;
    logic [1:0] op = 0;
    logic [31:0] owner = 17, saved_owner = 0;
    logic [63:0] expected_epoch = 0, epoch = 0, high_water = 0;
    logic root_valid = 1, anchor_valid = 1, occupied = 0, bank = 0;
    logic [255:0] root_key = 256'h000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f;
    logic anchor_ack = 0, anchor_error = 0;
    logic in_valid = 0, out_ready = 0;
    logic [63:0] in_pair = 0;
    logic media_idle = 1, media_done = 0, media_error = 0;
    logic [127:0] media_rdata = 0;
    wire ready, staged, done, error, reserve_req, commit_req, commit_bank, commit_occupied;
    wire [63:0] ticket, out_pair;
    wire [31:0] commit_owner;
    wire in_ready, out_valid, media_req, media_write, media_bank;
    wire [8:0] media_index;
    wire [127:0] media_wdata;
    quarc_key_record #(.TimeoutBits(8)) dut (.*);
    always #5 clk = !clk;
    initial #5000000 $fatal(1,"TIMEOUT");
    localparam logic [63:0] Base = 64'h1122334400000000;
    logic [127:0] reference [0:272];
    logic [127:0] storage [0:1][0:272];
    logic stall = 0, corrupt_read = 0, authenticated = 0;
    integer writes = 0;

    // Model durable, exclusive services. Their contents survive DUT reset.
    always @(posedge clk) begin
        anchor_ack <= (reserve_req || commit_req) && !anchor_ack;
        if (anchor_ack && reserve_req) begin
            if (ticket !== high_water+1) $fatal(1,"counter reuse");
            high_water <= ticket;
        end
        if (anchor_ack && commit_req) begin
            if (ticket !== high_water || ticket <= epoch || bank == commit_bank)
                $fatal(1,"invalid commit");
            epoch <= ticket;
            bank <= commit_bank;
            occupied <= commit_occupied;
            saved_owner <= commit_owner;
        end
        media_done <= 0;
        if (media_req && !media_done && !stall) begin
            media_done <= 1;
            if (media_write) begin
                if (bank == media_bank || media_index > 272) $fatal(1,"bad write");
                if (high_water == 1 && media_wdata !== reference[media_index])
                    $fatal(1,"AES-GCM mismatch at block %d got %h",media_index,media_wdata);
                storage[media_bank][media_index] <= media_wdata;
                writes <= writes + 1;
            end else media_rdata <= storage[media_bank][media_index] ^ {127'b0,corrupt_read};
        end
        if (!rst_n || request) authenticated <= 0;
        else if (media_req && media_done && op == 0 && media_index == 272 &&
                 media_rdata == dut.sealed_block) authenticated <= 1;
        if (out_valid && !authenticated) $fatal(1,"early plaintext");
        if (!out_valid && out_pair !== 0) $fatal(1,"unmasked output");
        if (!media_write && media_wdata !== 0) $fatal(1,"unmasked media data");
    end

    task automatic tick;
        @(negedge clk);
    endtask
    task automatic idle;
        while (ready !== 1) tick();
        if ({dut.key,dut.q,dut.h,dut.mask,dut.data,dut.sealed_block,dut.aes.rk} !== '0)
            $fatal(1,"uncleared state");
        for (integer j=0;j<272;j++)
            if (dut.quarantine[j] !== 0) $fatal(1,"uncleared buffer");
    endtask
    task automatic reboot;
        rst_n = 0;
        tick();
        rst_n = 1;
        tick();
        idle();
    endtask
    task automatic launch(input logic [1:0] command);
        idle();
        op = command;
        request = 1;
        tick();
        request = 0;
    endtask
    task automatic rejected;
        while (!error) begin
            if (out_valid || done || staged) $fatal(1,"failed open");
            tick();
        end
        tick();
        idle();
    endtask
    task automatic feed(input integer count, input logic [63:0] base);
        launch(1);
        for (integer j=0;j<count;j++) begin
            while (!in_ready) begin
                if (error) $fatal(1,"input rejected");
                tick();
            end
            in_valid = 1;
            in_pair = base + 64'(j);
            tick();
            in_valid = 0;
        end
    endtask
    task automatic stage;
        while (!staged) begin
            if (error || done) $fatal(1,"premature publication result");
            tick();
        end
    endtask
    task automatic commit_record;
        stage();
        publish = 1;
        tick();
        publish = 0;
        while (!done) begin
            if (error) $fatal(1,"publication failed");
            tick();
        end
        expected_epoch = epoch;
        tick();
        idle();
    endtask
    task automatic recover(input logic [63:0] base);
        launch(0);
        for (integer j=0;j<544;j++) begin
            while (!out_valid) begin
                if (error || done) $fatal(1,"recovery failed");
                tick();
            end
            if (j%41 == 0) repeat (3) tick();
            if (!out_valid || out_pair !== base + 64'(j)) $fatal(1,"pair %d",j);
            out_ready = 1;
            tick();
            out_ready = 0;
        end
        if (done !== 1) $fatal(1,"missing completion");
        idle();
    endtask

    initial begin
        $readmemh("tb/vectors/key_record.mem",reference);
        reboot();
        launch(0); rejected();
        root_valid = 0;
        launch(1); rejected();
        root_valid = 1;
        anchor_valid = 0;
        launch(1); rejected();
        anchor_valid = 1;
        launch(1);
        anchor_error = 1;
        tick();
        anchor_error = 0;
        rejected();
        if (high_water != 0 || writes != 0) $fatal(1,"failed reservation");
        feed(544,Base);
        commit_record();
        if (writes != 273 || epoch != 1 || !bank) $fatal(1,"first record");
        reboot();
        recover(Base);
        owner = 18;
        launch(0); rejected();
        launch(2); rejected();
        owner = 17;
        saved_owner = 18;
        owner = 18;
        launch(0); rejected(); // authenticating a record under different metadata
        saved_owner = 17;
        owner = 17;
        launch(0);
        wait (media_req);
        @(negedge clk);
        media_error = 1;
        tick();
        media_error = 0;
        rejected();
        // Interrupted replacement consumes a nonce even without publication.
        feed(31,2);
        reboot();
        if (high_water != 2 || epoch != 1) $fatal(1,"interrupted update");
        recover(Base);
        feed(544,3);
        stage();
        reboot();
        if (high_water != 3 || epoch != 1) $fatal(1,"staged update");
        recover(Base);
        feed(544,4);
        stage();
        publish = 1;
        wait (commit_req && anchor_ack);
        @(posedge clk);
        tick();
        publish = 0;
        reboot();
        if (epoch != 4 || bank) $fatal(1,"lost commit");
        launch(0); rejected(); // stale handle
        expected_epoch = 4;
        recover(4);
        storage[0][271] = storage[0][271] ^ 1;
        launch(0); rejected();
        storage[0][271] = storage[0][271] ^ 1;
        storage[0][272] = storage[0][272] ^ 1;
        launch(0); rejected();
        storage[0][272] = storage[0][272] ^ 1;
        root_key[0] = !root_key[0];
        launch(0); rejected();
        root_key[0] = !root_key[0];
        launch(0);
        wait (out_valid);
        @(negedge clk);
        grant = 0;
        #1;
        if (out_valid || out_pair !== 0) $fatal(1,"revoked");
        tick();
        grant = 1;
        rejected();
        stall = 1;
        launch(0); rejected();
        stall = 0;
        corrupt_read = 1;
        feed(2,5);
        rejected();
        corrupt_read = 0;
        if (high_water != 5 || epoch != 4) $fatal(1,"bad readback");
        feed(544,6);
        commit_record();
        if (!bank || epoch != 6) $fatal(1,"replacement");
        // Replay an old complete record in the same bank under the same owner.
        for (integer j=0;j<273;j++) storage[1][j] = reference[j];
        launch(0); rejected();
        launch(2); commit_record();
        reboot();
        if (occupied || epoch != 7 || saved_owner != 0) $fatal(1,"retirement");
        launch(0); rejected();
        launch(1);
        wait (in_ready);
        @(negedge clk);
        abort_op = 1;
        tick();
        abort_op = 0;
        rejected();
        if (high_water != 8 || epoch != 7 || occupied) $fatal(1,"abort after reserve");
        high_water = '1;
        launch(1); rejected();
        $display("PASS encrypted ML-KEM key record, power loss, replay, revocation and retirement");
        $finish;
    end
endmodule
`default_nettype wire
