// SPDX-License-Identifier: Apache-2.0
// Reference integration only. Read-only storage models stand in
// for platform hardware. No trial can commit here.
`timescale 1ns/1ps
`default_nettype none
module tb_rot_boot;
    logic clk=0, cold=0, select_slot=0, start=0, corrupt=0, revoke=0;
    logic [31:0] attempt=0, policy[0:6], media[0:130], payload[0:63];
    logic [255:0] measurement[0:0];
    wire slot_ready, slot_fault, staged, load, push, last, accept, locked, image_fault;
    wire slot_req, slot_write, policy_req, policy_write, policy_fault;
    wire [31:0] slot_addr, size, word_in, length, minimum;
    wire [2:0] policy_addr;
    logic policy_done;
    always_ff @(posedge clk) policy_done <= cold && policy_req && !policy_done;
    wire [1:0] slot, source;
    wire rom, app, ready, verifying, trial, debug_en;
    wire protected_map, denied_probe;
    wire pmp = protected_map && !revoke;
    wire [3:0] failure;
    wire wr, verdict, signed_ok, key_ok, read_en, fetch, marker, valid, denied;
    wire [31:0] addr, data, id, version, offset, word_out;
    wire [3:0] be;
    wire [1:0] verdict_source;
    wire [255:0] digest;
    always #5 clk=!clk;
    initial begin
        $readmemh("build/rot-rom.app",payload);
        $readmemh("build/rot-rom.appdigest",measurement);
    end

    quarc_rot_slots #(.AddrBits(6)) slots (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(1'b0),
        .ready_o(slot_ready), .fault_o(slot_fault), .start_i(select_slot),
        .install_i(1'b0), .grant_i(1'b1), .words_i(0), .valid_i(1'b0),
        .last_i(1'b0), .data_i(0), .load_o(load), .push_o(push), .last_o(last),
        .words_o(size), .data_o(word_in), .source_o(slot), .load_ready_i(accept),
        .locked_i(locked), .image_fault_i(image_fault), .staged_o(staged),
        .publish_i(1'b0), .confirmed_i(1'b0), .confirmed_source_i(2'b0),
        .req_o(slot_req), .write_o(slot_write), .addr_o(slot_addr),
        .idle_i(1'b1), .done_i(slot_req), .error_i(1'b0), .rdata_i(media[slot_addr])
    );
    quarc_rot_image #(.AddrBits(6)) window (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(1'b0),
        .start_i(load), .load_grant_i(1'b1), .words_i(size), .source_i(slot),
        .valid_i(push), .last_i(last), .data_i(word_in), .ready_o(accept),
        .locked_o(locked), .fault_o(image_fault), .words_o(length), .source_o(source),
        .rom_enable_i(rom), .app_enable_i(app), .read_i(read_en || fetch),
        .fetch_i(fetch), .offset_i(fetch ? offset : {20'b0,addr[13:2]}),
        .valid_o(valid), .error_o(denied), .data_o(word_out)
    );
    quarc_rot_managed policy_core (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(1'b0),
        .factory_i(1'b0), .factory_grant_i(1'b0), .eligible_i(1'b0),
        .isolated_i(1'b0), .init_start_i(1'b0), .init_floor_i(0),
        .req_o(policy_req), .write_o(policy_write), .addr_o(policy_addr),
        .idle_i(1'b1), .done_i(policy_done), .error_i(1'b0), .rdata_i(policy[policy_addr]),
        .fault_o(policy_fault), .trust_valid_i(1'b1), .pmp_locked_i(pmp),
        .ram_locked_i(locked && staged), .wipe_done_i(1'b0), .debug_enable_o(debug_en),
        .rom_enable_o(rom), .app_enable_o(app), .verify_ready_o(verifying),
        .start_ready_o(ready), .trial_o(trial), .floor_o(minimum), .failure_o(failure),
        .start_i(start), .attempt_i(attempt), .source_i(source), .image_i(measurement[0]),
        .verdict_valid_i(verdict), .signature_ok_i(signed_ok), .key_allowed_i(key_ok),
        .verdict_attempt_i(id), .version_i(version), .verdict_source_i(verdict_source),
        .verdict_image_i(digest), .health_valid_i(1'b0), .health_ok_i(1'b0),
        .health_attempt_i(0), .commit_i(1'b0), .commit_attempt_i(0),
        .recovery_ok_i(1'b0), .recovery_version_i(0)
    );
    quarc_rom_response bridge (
        .clk_i(clk), .rst_ni(cold), .rom_enable_i(rom), .verify_ready_i(verifying),
        .write_i(wr), .trusted_master_i(verifying && !app), .addr_i(addr),
        .data_i(data), .be_i(be), .verdict_valid_o(verdict), .signature_ok_o(signed_ok),
        .key_allowed_o(key_ok), .verdict_attempt_o(id), .version_o(version),
        .verdict_source_o(verdict_source), .verdict_image_o(digest)
    );

    // Start the immutable setup code in Idle. Keep the CPU and its
    // protection registers live through verification, cleanup and MRET.
    logic running;
    // Withdraw the CPU grant in the same cycle as the external fault.
    // The window deliberately discards outstanding replies on revocation.
    wire run = cold && !revoke && running;
    always_ff @(posedge clk) running <= cold && staged && (rom || app);
    rot_rom_cpu #(.Metadata("build/rot-rom.appmeta"), .Code("build/rot-rom.handoff")) cpu (
        .protected_map(protected_map), .denied_probe(denied_probe),
        .clk(clk), .run(run), .application(app), .corrupt(corrupt),
        .attempt(attempt), .source(source), .words(length), .minimum(minimum),
        .digest(measurement[0]), .ram_read(read_en), .ram_valid(valid),
        .ram_word(word_out), .write(wr), .addr(addr), .data(data), .be(be),
        .fetch(fetch), .fetch_offset(offset), .marker(marker)
    );

    logic approved, fetched;
    integer wipe_count;

    always_ff @(posedge clk) begin
        if (!cold) begin
            approved <= 0;
            fetched <= 0;
            wipe_count <= 0;
        end else begin
            if (app && cpu.dreq && addr[31:14] == 18'h08000) begin
                if (!cpu.we || be != 15 || data != 0 || addr != 32'h2000_0000 + 4*wipe_count)
                    $fatal(1,"scratch wipe ordering");
                wipe_count <= wipe_count + 1;
            end
            if (verdict) approved <= signed_ok && key_ok;
            if (slot_write || policy_write || slot_fault || policy_fault || image_fault ||
                denied || debug_en || (rom && app)) $fatal(1,"boot isolation");
            if ((app || fetch || marker) && !(approved && trial && locked && staged && pmp))
                $fatal(1,"unapproved application");
            if (fetch) begin
                if (!fetched && (offset != 32 || wipe_count != 4096)) $fatal(1,"wrong reset vector");
                fetched <= 1;
            end
            if (marker && !fetched) $fatal(1,"marker before fetch");
        end
    end

    task automatic tick;
        @(negedge clk);
    endtask
    task automatic boot(input bit bank, bad_signature, changed, rollback);
        logic [33:0] record;
        integer base;
        bit good;
        cold=0; tick();
        revoke=0; attempt++; corrupt=bad_signature;
        good=!(bad_signature || changed || rollback);
        record={2'd2,rollback ? 32'd6 : 32'd3};
        {policy[2],policy[1],policy[0]}={28'd0,~record,record};
        policy[6]=2;
        media[0]=bank ? 2 : 1;
        media[1]=0; media[66]=0;
        base=bank ? 66 : 1;
        media[base]=64;
        for (int i=0;i<64;i++)
            media[base+1+i]=payload[i] ^ (changed && i==33 ? 32'h0010_0000 : 0);
        cold=1;
        while (!slot_ready) tick();
        select_slot=1; tick(); select_slot=0;
        repeat (2000) begin
            if (ready) break;
            tick();
        end
        if (!ready || !protected_map) $fatal(1,"PMP setup failed pc=%h",cpu.pc);
        if (source !== {1'b0,bank} || length != 64 || minimum != record[31:0])
            $fatal(1,"wrong snapshot");
        start=1; tick(); start=0;
        while (!verdict) tick();
        if (signed_ok !== good || id !== attempt || verdict_source !== source ||
            digest !== measurement[0] || version !== (good ? 5 : 0))
            $fatal(1,"wrong verdict");
        tick();
        if (good) begin
            if (!trial || !app) $fatal(1,"missing trial");
            repeat (100000) begin
                if (marker) break;
                tick();
            end
            if (!marker) $fatal(1,"application did not execute");
            repeat (32) begin
                if (denied_probe) break;
                tick();
            end
            if (!denied_probe) $fatal(1,"missing user PMP fault");
            tick(); revoke=1; #1;
            if (run || app || fetch || valid || marker) $fatal(1,"late revocation");
            tick(); revoke=0;
        end
        repeat (12) begin
            tick();
            if (app || fetch || marker || (!good && (fetched || failure != 6)))
                $fatal(1,"unexpected execution");
        end
        $display("slot=%b corrupt=%b changed=%b rollback=%b executed=%b",
                 bank,bad_signature,changed,rollback,fetched);
        $fflush();
    endtask
    initial begin
        boot(1,0,0,1);
        boot(0,0,0,0);
        boot(1,1,0,0);
        boot(0,0,1,0);
        boot(1,0,0,0);
        $display("PASS: managed RoT, A/B staging, signed Ibex execution and revocation");
        $finish;
    end
    initial #2000000000 $fatal(1,"boot timeout");
endmodule
`default_nettype wire
