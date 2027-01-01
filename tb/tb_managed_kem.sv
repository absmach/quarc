// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_managed_kem;
    logic clk = 0, por_n = 0, rst_n = 0, access_i = 1, program_i = 1, factory_i = 1;
    logic [255:0] factory_key_i = 256'h000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f;
    logic otp_quiet_i = 1, otp_done_i = 0, otp_error_i = 0;
    logic [63:0] otp_data_i = 0;

    logic scrub_only = 0;
    wire revoked_o, lc_wipe, wipe_done_o;
    wire wipe_req_i = lc_wipe || scrub_only;
    wire otp_start_o, otp_program_o, factory_done_o;
    wire [5:0] otp_slot_o;
    wire [63:0] otp_data_o;
    logic grant = 1, abort_op = 0, request = 0;
    logic [1:0] op = 0;
    logic rotate_i = 0;
    logic [31:0] owner = 17;
    logic [63:0] expected_epoch = 0;
    wire ready, usable, done, error, storage_fault, full, occupied;
    wire [63:0] epoch;
    logic [8:0] pk_addr = 0;
    logic entropy_valid = 1, entropy_fail = 0, ct_valid = 0;
    logic [31:0] entropy_word = 370, ct_data = 0;
    wire pk_valid, entropy_ready, ct_ready, session_valid;
    wire [31:0] pk_data;
    wire [255:0] session0, session1;
    wire cs_n, sck, mosi;
    logic miso = 0;
    logic store_reset = 0;
    logic isolated_i = 0, boot_confirmed_i = 0, transition_i = 0;
    logic [1:0] target = 0;
    logic authorized = 0;
    wire policy_valid_i, policy_fault_i, lifecycle_fault_i, policy_error_o;
    wire [1:0] policy_state_i, lifecycle_i;
    wire advance, published, denied, selector_we;
    wire [1:0] bank_we, selector_data;
    wire [67:0] bank_data;
    logic [67:0] bank0 = {~34'd1,34'd1}, bank1 = 0;
    logic [1:0] selector = 2'b10;
    logic hold_restore = 0, sealed = 0;
    always @(posedge clk) begin
        if (!por_n) sealed <= 0;
        else if (factory_done_o) sealed <= 1;
    end
    policy_store store (
        .clk, .rst_n(por_n && !store_reset), .advance, .target, .confirm(1'b0), .verified_version(0),
        .ready(policy_valid_i), .fault(policy_fault_i), .state(policy_state_i),
        .version_floor(), .done(published), .denied, .program_ack(1'b1),
        .bank0, .bank1, .selector, .bank_we, .selector_we, .selector_data, .bank_data
    );
    lifecycle #(.Managed(1),.ColdReset(1)) lc (
        .clk, .cold_n(por_n), .rst_n, .advance, .target, .transition(transition_i),
        .authorized(authorized && policy_valid_i), .clients_idle(1'b1),
        .restore(policy_valid_i && !hold_restore), .restored_state(policy_state_i),
        .state(lifecycle_i), .fault(lifecycle_fault_i), .root_valid(sealed),
        .slot_valid(1'b1), .wipe_done(wipe_done_o), .wipe_req(lc_wipe), .transition_done(),
        .transition_err(), .bus_req(1'b0), .bus_we(1'b0), .bus_addr(8'b0),
        .bus_rdata(), .bus_ack(), .bus_err(), .command(8'b0), .allowed()
    );
    quarc_managed_kem dut (.*);
    always #5 clk = !clk;
    initial #2000000 $fatal(1,"timeout");
    `include "tb/key_otp_model.svh"
    always @(posedge clk) begin
        if (bank_we[0]) bank0 <= bank_data;
        if (bank_we[1]) bank1 <= bank_data;
        if (selector_we) selector <= selector_data;
        if (denied) $fatal(1,"policy rejected");
        if (otp_start_o && (!policy_valid_i || policy_state_i != lifecycle_i ||
            transition_i || policy_error_o)) $fatal(1,"untrusted transfer");
        if (otp_program_o && (!isolated_i || (otp_slot_o == 41 ?
            lifecycle_i != 3 : lifecycle_i != 0))) $fatal(1,"unauthorized burn");
        if (ready && (!boot_confirmed_i || lifecycle_i == 0 || lifecycle_i == 3))
            $fatal(1,"service outside runtime");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    // Deposit nonzero residue in every private RAM before the sweep.
    task automatic dirty;
        for (integer n=0;n<3808;n++) begin
            dut.core.kem.controller.slots.bank0.mem[n] = '1;
            dut.core.kem.controller.slots.bank1.mem[n] = '1;
        end
        for (integer n=0;n<272;n++) dut.core.kem.controller.record.quarantine[n] = '1;
        for (integer n=0;n<768;n++) dut.core.kem.engine.vec[n] = '1;
        for (integer n=0;n<256;n++) dut.core.kem.engine.acc[n] = '1;
    endtask
    task automatic check_clean;
        if (!wipe_req_i || !revoked_o || !wipe_done_o || storage_fault ||
            dut.core.anchor.root !== 0 || dut.core.kem.controller.record.key !== 0 ||
            {dut.core.kem.result0,dut.core.kem.result1} !== 0) $fatal(1,"wipe handshake");
        check_memories();
        tick();
        if (wipe_req_i || wipe_done_o || ready) $fatal(1,"lifecycle did not accept wipe");
    endtask
    task automatic check_memories;
        for (integer n=0;n<3808;n++)
            if ({dut.core.kem.controller.slots.bank0.mem[n],
                 dut.core.kem.controller.slots.bank1.mem[n]} !== 0) $fatal(1,"slot residue %d",n);
        for (integer n=0;n<272;n++)
            if (dut.core.kem.controller.record.quarantine[n] !== 0) $fatal(1,"record residue %d",n);
        for (integer n=0;n<768;n++)
            if (dut.core.kem.engine.vec[n] !== 0) $fatal(1,"vector residue %d",n);
        for (integer n=0;n<256;n++)
            if (dut.core.kem.engine.acc[n] !== 0) $fatal(1,"accumulator residue %d",n);
    endtask
    task automatic blocked;
        repeat (8) begin
            tick();
            if (otp_start_o || ready || session_valid || dut.core.root_key !== 0 ||
                revoked_o || factory_done_o) $fatal(1,"isolation");
        end
    endtask
    task automatic publish(input logic [1:0] dest);
        target = dest;
        authorized = 1;
        transition_i = 1;
        tick();
        transition_i = 0;
        authorized = 0;
        while (!published) tick();
        if (policy_state_i != dest || !policy_valid_i) $fatal(1,"publication");
    endtask
    task automatic cold_boot;
        por_n = 0;
        rst_n = 0;
        repeat (3) tick();
        por_n = 1;
        rst_n = 1;
    endtask
    initial begin
        // The store returns state 3 while loading and on corruption.
        // Neither the sentinel nor a fault can authorize destruction.
        selector = 0;
        factory_i = 0;
        isolated_i = 1;
        cold_boot();
        blocked();
        if (!policy_error_o || burns != 0) $fatal(1,"invalid policy accepted");
        selector = 2'b10;
        factory_i = 1;
        isolated_i = 0;
        cold_boot();
        blocked();
        isolated_i = 1;
        program_i = 0;
        blocked();
        program_i = 1;
        while (!factory_done_o) tick();
        if (burns != 9) $fatal(1,"factory");
        tick();
        publish(1);
        factory_key_i = 0;
        blocked(); // stale factory grant after manufacture
        factory_i = 0;
        isolated_i = 0;
        blocked(); // no verified boot
        boot_confirmed_i = 1;
        while (!ready) tick();
        if (!dut.write_enable) $fatal(1,"provisioning disabled");
        publish(2);
        while (!ready) tick();
        op = 1;
        request = 1;
        tick();
        request = 0;
        if (!error || burns != 9 || dut.write_enable) $fatal(1,"locked write");
        rotate_i = 1;
        request = 1;
        tick();
        request = 0;
        rotate_i = 0;
        if (!error || burns != 9 || dut.write_enable) $fatal(1,"locked rotation");
        // Exercise a fresh sweep from a fully idle service. This request
        // alone must not burn OTP or acknowledge a terminal transition.
        dirty();
        scrub_only = 1;
        repeat (3808) begin
            tick();
            if (ready || dut.scrubbed || otp_start_o || wipe_done_o) $fatal(1,"early scrub");
        end
        while (!dut.scrubbed) tick();
        if (wipe_done_o || burns != 9 || dut.core.anchor.root !== 0)
            $fatal(1,"unpublished wipe");
        check_memories();
        scrub_only = 0;
        while (!ready) tick();
        target = 3;
        transition_i = 1;
        tick();
        transition_i = 0;
        if (policy_state_i != 2 || burns != 9) $fatal(1,"unauthorized transition");
        isolated_i = 1;
        hold_restore = 1;
        publish(3);
        blocked(); // policy is durable but lifecycle has not caught up
        hold_restore = 0;
        while (!otp_program_o) tick();
        if (otp_slot_o != 41) $fatal(1,"wrong slot");
        // Cut power before the programming edge. Only policy and OTP survive.
        cold_boot();
        if (burns != 9 || cells[41] !== 0) $fatal(1,"premature programming");
        boot_confirmed_i = 0;
        isolated_i = 0;
        dirty();
        blocked();
        program_i = 0;
        isolated_i = 1;
        blocked();
        program_i = 1;
        while (!revoked_o) tick();
        if (burns != 10 || policy_error_o) $fatal(1,"missing retry");
        if (!wipe_req_i || wipe_done_o) $fatal(1,"marker alone acknowledged");
        repeat (1000) tick();
        if (wipe_done_o) $fatal(1,"early wipe");
        // A warm reset mid-sweep must start again, even with a valid fuse.
        rst_n = 0;
        tick();
        dirty();
        rst_n = 1;
        repeat (3808) begin
            tick();
            if (wipe_done_o) $fatal(1,"stale wipe");
        end
        while (!wipe_done_o) tick();
        check_clean();

        // Opposite order. Deny programming until all volatile state is clean.
        cold_boot();
        program_i = 0;
        dirty();
        while (!dut.scrubbed) tick();
        if (!wipe_req_i || wipe_done_o) $fatal(1,"scrub alone acknowledged");
        program_i = 1;
        while (!wipe_done_o) tick();
        check_clean();
        if (burns != 10) $fatal(1,"duplicate burn");
        // Feed an older, internally consistent bank on a warm store reload.
        store_reset = 1;
        rst_n = 0;
        tick();
        selector = ~selector;
        store_reset = 0;
        tick();
        rst_n = 1;
        tick();
        if (policy_fault_i || !policy_valid_i || policy_state_i != 2 || !policy_error_o)
            $fatal(1,"rollback not detected");
        store_reset = 1;
        rst_n = 0;
        tick();
        selector = ~selector;
        store_reset = 0;
        tick();
        rst_n = 1;
        blocked();
        if (!policy_error_o || burns != 10) $fatal(1,"warm recovery");
        // An unreadable marker blocks acknowledgement even after cleanup.
        cells[41] = 1;
        cold_boot();
        while (!dut.scrubbed) begin
            tick();
            if (wipe_done_o || ready) $fatal(1,"torn marker accepted");
        end
        if (!storage_fault || !wipe_req_i || !dut.scrubbed) $fatal(1,"missing fault");
        $display("PASS managed key provisioning, lock, RMA retry and coordinated wipe");
        $finish;
    end
endmodule
`default_nettype wire
