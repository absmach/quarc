// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_key_anchor;
    localparam logic [255:0] Key = 256'h0123456789abcdef00112233445566778899aabbccddeeff1020304050607080;
    logic clk = 0, rst_n = 0, access_i = 1, program_i = 1, factory_i = 0;
    logic [255:0] factory_key_i = Key;
    logic otp_quiet_i = 1, otp_done_i = 0, otp_error_i = 0;
    logic [63:0] otp_data_i = 0;
    logic revoke_i = 0;
    wire revoked_o;
    wire otp_start_o, otp_program_o, factory_done_o;
    wire [5:0] otp_slot_o;
    wire [63:0] otp_data_o;
    wire anchor_valid, anchor_error, anchor_ack, full, occupied, bank;
    wire [255:0] root_key;
    wire [31:0] saved_owner;
    wire [63:0] epoch, high_water;
    logic reserve_req = 0, commit_req = 0, commit_bank = 0, commit_occupied = 0;
    logic [63:0] ticket = 0;
    logic [31:0] commit_owner = 0;
    quarc_key_anchor #(.TimeoutBits(5)) dut (.*);
    logic [63:0] saved [0:7];
    always #5 clk = !clk;
    initial #150000 $fatal(1,"TIMEOUT");
    `include "tb/key_otp_model.svh"
    always @(posedge clk) begin
        if (!anchor_valid && (root_key !== 0 || anchor_ack || occupied || epoch !== 0))
            $fatal(1,"invalid outputs");
        if (anchor_valid && (root_key !== Key || epoch > high_water || factory_i))
            $fatal(1,"invalid anchor");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic reset(input logic provision);
        rst_n = 0;
        reserve_req = 0;
        commit_req = 0;
        factory_i = provision;
        repeat (2) tick();
        if (dut.root !== 0) $fatal(1,"uncleared root");
        rst_n = 1;
    endtask
    task automatic boot;
        reset(0);
        while (!anchor_valid) begin
            if (anchor_error) $fatal(1,"scan failed");
            tick();
        end
    endtask
    task automatic fail_closed;
        while (!anchor_error) begin
            if (anchor_ack || factory_done_o) $fatal(1,"accepted fault");
            tick();
        end
        repeat (4) begin
            tick();
            if (!anchor_error || anchor_valid || otp_start_o || dut.root !== 0) $fatal(1,"fault lost");
        end
    endtask
    task automatic check_revoked;
        repeat (12) begin
            tick();
            if ((otp_start_o && (otp_slot_o != 41 || otp_program_o)) ||
                anchor_error || anchor_valid || factory_done_o || dut.root !== 0)
                $fatal(1,"revoked partition accessed");
        end
        if (!revoked_o) $fatal(1,"revocation missing");
    endtask
    task automatic reserve;
        ticket = high_water + 1;
        reserve_req = 1;
        while (!anchor_ack) tick();
        tick();
        reserve_req = 0;
        if (high_water !== ticket) $fatal(1,"lost ticket");
    endtask
    task automatic publish(input logic [31:0] client);
        commit_owner = client;
        commit_bank = !bank;
        commit_occupied = client != 0;
        commit_req = 1;
        while (!anchor_ack) tick();
        tick();
        commit_req = 0;
        if (epoch !== ticket || bank !== commit_bank || saved_owner !== client)
            $fatal(1,"publication");
    endtask
    initial begin
        reset(0); fail_closed(); // blank is not a provisioned device
        factory_key_i = 0;
        reset(1); fail_closed();
        if (burns != 0) $fatal(1,"zero key burned");
        factory_key_i = '1;
        reset(1); fail_closed();
        factory_key_i = Key;
        program_i = 0;
        reset(1); fail_closed();
        if (burns != 0) $fatal(1,"burned an erased key or without permission");
        program_i = 1;
        reset(1);
        while (!factory_done_o) tick();
        if (burns != 9 || dut.root !== 0) $fatal(1,"factory word count or root kept");
        reset(1); fail_closed();
        if (burns != 9) $fatal(1,"reprovisioned");
        factory_key_i = 0;
        boot();
        reserve(); publish(17);
        boot();
        if (!bank || !occupied || epoch != 1 || saved_owner != 17) $fatal(1,"key state");
        // Interrupt readback of a reservation already burned into OTP.
        ticket = 2;
        reserve_req = 1;
        wait (burns == 12);
        tick();
        boot();
        if (high_water != 2 || epoch != 1 || !bank) $fatal(1,"abandoned reservation");
        commit_bank = 0;
        commit_req = 1;
        fail_closed(); // a reservation cannot be resumed after reset
        boot();
        reserve();
        commit_owner = 0;
        commit_occupied = 0;
        commit_bank = 0;
        commit_req = 1;
        wait (burns == 14);
        tick();
        boot();
        if (epoch != 3 || occupied || bank) $fatal(1,"lost durable retirement");
        reserve(); publish(42);
        access_i = 0;
        #1;
        if (anchor_valid || root_key !== 0 || otp_start_o) $fatal(1,"access");
        tick();
        access_i = 1;
        boot();
        // A request that changes before its pulse burns nothing.
        ticket = high_water + 1;
        reserve_req = 1;
        burns = 0;
        tick();
        ticket = ticket + 1;
        fail_closed();
        if (burns != 0) $fatal(1,"burned a changed ticket");
        boot();
        while (!full) reserve();
        boot();
        if (!full || epoch != 4 || high_water != 16 || saved_owner != 42) $fatal(1,"full");
        ticket = 17;
        reserve_req = 1;
        fail_closed();
        // Inject broken macro observations in independent reset trials.
        cells[11] = 0;
        reset(0); fail_closed(); // gap
        cells[11] = {~32'd2,32'd2};
        cells[9] = 64'd1;
        reset(0); fail_closed(); // torn reservation
        cells[9] = {~32'd1,32'd1};
        cells[10] = 64'd17;
        reset(0); fail_closed(); // torn publication
        cells[10] = {~32'd17,32'd17};
        cells[12] = {~32'd42,32'd42};
        reset(0); fail_closed(); // owner change without retirement
        cells[12] = 0;
        cells[8] = 0;
        reset(0); fail_closed(); // provisioning seal missing
        cells[8] = {~32'h514b3031,32'h514b3031};
        cells[8] = {~32'd1,32'd1};
        reset(0); fail_closed(); // intact word, but not the seal
        cells[8] = {~32'h514b3031,32'h514b3031};
        // A sealed but trivial root, as left by a stuck OTP read path.
        for (integer v=0;v<2;v++) begin
            for (integer n=0;n<8;n++) begin
                saved[n] = cells[n];
                cells[n] = v ? 64'h00000000ffffffff : 64'hffffffff00000000;
            end
            reset(0); fail_closed();
            for (integer n=0;n<8;n++) cells[n] = saved[n];
        end
        stall = 1;
        reset(0); fail_closed();
        stall = 0;
        boot();
        // A read-only caller cannot burn the independent fuse.
        program_i = 0;
        revoke_i = 1;
        fail_closed();
        if (cells[41] !== 0 || revoked_o) $fatal(1,"unauthorized revocation");
        revoke_i = 0;
        program_i = 1;
        boot();
        // Cancel before the pulse. Never report success or release the
        // root again without a fresh scan.
        revoke_i = 1;
        #1;
        if (anchor_valid || root_key !== 0) $fatal(1,"delayed isolation");
        tick();
        revoke_i = 0;
        fail_closed();
        if (cells[41] !== 0 || revoked_o) $fatal(1,"premature burn");
        boot();
        if (!full || !occupied) $fatal(1,"lost full live slot");
        revoke_i = 1;
        while (!otp_program_o) tick();
        if (otp_slot_o != 41) $fatal(1,"wrong fuse");
        tick(); // Interrupt after programming but before verification.
        if (revoked_o || cells[41] !== {~32'h52455631,32'h52455631})
            $fatal(1,"premature ack or incorrect encoding");
        revoke_i = 0;
        reset(0); check_revoked();
        reset(1); check_revoked();
        revoke_i = 1;
        reset(0); check_revoked(); // idempotent on a fresh boot
        revoke_i = 0;

        // Separate torn revocation trial. Even one programmed bit
        // prevents access and cannot be mistaken for verified success.
        cells[41] = 0;
        burn_mask = 1;
        boot();
        revoke_i = 1;
        fail_closed();
        revoke_i = 0;
        if (cells[41] !== 1 || revoked_o) $fatal(1,"torn fuse");
        reset(0); fail_closed();
        reset(1); fail_closed();
        // Independent trial with one reservation left. Preempt the
        // normal writer while its last programming pulse completes.
        cells[41] = 0;
        cells[39] = 0;
        burn_mask = '1;
        boot();
        ticket = 16;
        reserve_req = 1;
        while (!otp_program_o) tick();
        if (otp_slot_o != 39) $fatal(1,"last reservation");
        tick();
        revoke_i = 1;
        reserve_req = 0;
        while (!revoked_o) begin
            tick();
            if (anchor_ack || anchor_valid || anchor_error || dut.root !== 0 ||
                (otp_start_o && otp_slot_o != 41)) $fatal(1,"preemption");
        end
        revoke_i = 0;
        reset(0); check_revoked();

        // Separate blank partition for an interrupted factory program.
        for (integer n=0;n<42;n++) cells[n] = 0;
        factory_key_i = Key;
        burn_mask = 64'hffff;
        reset(1); fail_closed();
        reset(0); fail_closed();
        $display("PASS OTP factory seal, readback, cold scans, consumed tickets, retirement, exhaustion and revocation");
        $finish;
    end
endmodule
`default_nettype wire
