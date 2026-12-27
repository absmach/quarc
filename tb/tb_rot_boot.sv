// SPDX-License-Identifier: Apache-2.0
// Reference integration only. Retained word arrays model storage.
// +confirm exercises installation, verification and durable acknowledgments.
`timescale 1ns/1ps
`default_nettype none
module tb_rot_boot;
    logic clk=0, cold=0, select_slot=0, start=0, corrupt=0, revoke=0;
    logic [31:0] attempt=0, policy[0:6], media[0:130], payload[0:63];
    logic [255:0] measurement[0:0];
    bit update = $test$plusargs("confirm");
    logic damage_backup=0, check_valid=0, check_ok=0, commit_req=0;
    logic pause=0, publish=0;
    logic [255:0] rescue_digest[0:0];
    wire check_ready, health_valid, health_ok, healthy, confirmed;
    wire recovery_ready, recovery_ok, recovery_fault, backup_verdict, backup_ok, backup_allowed;
    wire [31:0] recovery_version, backup_id, backup_version, health_attempt, policy_data;
    wire [255:0] backup_image;
    wire [1:0] backup_source;
    wire [31:0] slot_data;
    wire take, published, preferred;
    logic [31:0] sent;
    integer writes;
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
        if (update) begin
            $readmemh("build/rot-rom.release",payload);
            $readmemh("build/rot-rom.releasedigest",measurement);
            $readmemh("build/rot-rom.rescuedigest",rescue_digest);
        end else begin
            $readmemh("build/rot-rom.app",payload);
            $readmemh("build/rot-rom.appdigest",measurement);
        end
    end

    quarc_rot_slots #(.AddrBits(6)) slots (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(1'b0),
        .preferred_o(preferred), .ready_o(slot_ready), .fault_o(slot_fault), .start_i(select_slot),
        .install_i(update), .grant_i(1'b1), .words_i(64), .valid_i(sent < 64),
        .last_i(sent == 63), .data_i(payload[sent[5:0]]), .ready_data_o(take),
        .wdata_o(slot_data), .published_o(published), .load_o(load), .push_o(push), .last_o(last),
        .words_o(size), .data_o(word_in), .source_o(slot), .load_ready_i(accept),
        .locked_i(locked), .image_fault_i(image_fault), .staged_o(staged),
        .publish_i(publish), .confirmed_i(confirmed), .confirmed_source_i(source),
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
        .req_o(policy_req), .write_o(policy_write), .addr_o(policy_addr), .wdata_o(policy_data),
        .idle_i(1'b1), .done_i(policy_done), .error_i(1'b0), .rdata_i(policy[policy_addr]),
        .fault_o(policy_fault), .trust_valid_i(!recovery_fault), .pmp_locked_i(pmp),
        .ram_locked_i(locked), .wipe_done_i(1'b0), .debug_enable_o(debug_en),
        .rom_enable_o(rom), .app_enable_o(app), .verify_ready_o(verifying),
        .start_ready_o(ready), .trial_o(trial), .floor_o(minimum), .failure_o(failure),
        .start_i(start), .attempt_i(attempt), .source_i(source), .image_i(measurement[0]),
        .verdict_valid_i(verdict), .signature_ok_i(signed_ok), .key_allowed_i(key_ok),
        .verdict_attempt_i(id), .version_i(version), .verdict_source_i(verdict_source),
        .verdict_image_i(digest), .health_valid_i(health_valid), .health_ok_i(health_ok),
        .health_attempt_i(health_attempt), .healthy_o(healthy), .confirmed_o(confirmed),
        .commit_i(commit_req), .commit_attempt_i(attempt),
        .recovery_ok_i(recovery_ok), .recovery_version_i(recovery_version)
    );
    quarc_rom_response bridge (
        .clk_i(clk), .rst_ni(cold), .rom_enable_i(rom), .verify_ready_i(verifying),
        .write_i(wr && !addr[6]), .trusted_master_i(verifying && !app), .addr_i(addr),
        .data_i(data), .be_i(be), .verdict_valid_o(verdict), .signature_ok_o(signed_ok),
        .key_allowed_o(key_ok), .verdict_attempt_o(id), .version_o(version),
        .verdict_source_o(verdict_source), .verdict_image_o(digest)
    );

    quarc_rom_response #(.Base(32'h4000_0040)) backup_port (
        .clk_i(clk), .rst_ni(cold), .rom_enable_i(1'b1), .verify_ready_i(recovery_ready),
        .write_i(wr && addr[6]), .trusted_master_i(verifying && !app),
        .addr_i(addr), .data_i(data), .be_i(be), .verdict_valid_o(backup_verdict),
        .signature_ok_o(backup_ok), .key_allowed_o(backup_allowed),
        .verdict_attempt_o(backup_id), .version_o(backup_version),
        .verdict_source_o(backup_source), .verdict_image_o(backup_image)
    );
    quarc_rot_recovery evidence (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(1'b0),
        .start_i(start && update), .locked_i(update), .attempt_i(attempt),
        .candidate_source_i(source), .recovery_source_i(2'd2), .recovery_image_i(rescue_digest[0]),
        .verdict_valid_i(backup_verdict), .signature_ok_i(backup_ok), .key_allowed_i(backup_allowed),
        .verdict_attempt_i(backup_id), .version_i(backup_version), .verdict_source_i(backup_source),
        .verdict_image_i(backup_image), .ready_o(recovery_ready), .fault_o(recovery_fault),
        .recovery_ok_o(recovery_ok), .recovery_version_o(recovery_version)
    );
    quarc_rot_health monitor (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(1'b0),
        .trial_i(trial), .progress_i(marker), .attempt_i(attempt),
        .check_valid_i(check_valid), .check_ok_i(check_ok), .check_attempt_i(attempt),
        .check_ready_o(check_ready), .health_valid_o(health_valid),
        .health_ok_o(health_ok), .health_attempt_o(health_attempt)
    );

    // Start the immutable setup code in Idle. Keep the CPU and its
    // protection registers live through verification, cleanup and MRET.
    logic running;
    // Withdraw the CPU grant in the same cycle as the external fault.
    // The window deliberately discards outstanding replies on revocation.
    wire run = cold && !revoke && failure == 0 && running;
    always_ff @(posedge clk) running <= cold && (pause || (staged && (rom || app)));
    rot_rom_cpu #(.Metadata("build/rot-rom.appmeta"), .Code("build/rot-rom.handoff")) cpu (
        .protected_map(protected_map), .denied_probe(denied_probe),
        .clk(clk && !pause), .run(run), .update(update), .damage_backup(damage_backup),
        .backup_digest(rescue_digest[0]), .application(app), .corrupt(corrupt),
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
            sent <= 0;
            writes <= 0;
        end else begin
            if (app && cpu.dreq && addr[31:14] == 18'h08000) begin
                if (!cpu.we || be != 15 || data != 0 || addr != 32'h2000_0000 + 4*wipe_count)
                    $fatal(1,"scratch wipe ordering");
                wipe_count <= wipe_count + 1;
            end
            if (verdict) begin
                if (update && !recovery_ok) $fatal(1,"candidate before recovery");
                approved <= signed_ok && key_ok;
            end
            if (take) sent <= sent+1;
            if (slot_write) begin
                if (!update || slot_addr>130 || (slot_addr!=0 && slot_addr<66))
                    $fatal(1,"preferred slot write");
                if (slot_addr==0 && (!confirmed || minimum!=5 || slot_data!=2))
                    $fatal(1,"premature slot publication");
                media[slot_addr] <= slot_data;
            end
            if (policy_write && policy_done) begin
                if (!pause || !update || !check_ok || !recovery_ok || app || rom ||
                    policy_addr != 3+writes || writes>=4) $fatal(1,"unsafe policy write");
                writes <= writes+1;
                policy[policy_addr] <= policy_data;
            end
            if (slot_fault || policy_fault || image_fault ||
                denied || debug_en || (rom && app)) $fatal(1,"boot isolation");
            if ((app || fetch || marker) && !(approved && (trial || healthy || confirmed) && locked && pmp))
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
        start=1; tick(); start=0; #1;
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
    task automatic install(input bit damage, approve);
        logic [33:0] record;
        cold=0; pause=0; tick();
        damage_backup=damage; check_ok=0; attempt++;
        record={2'd2,32'd3};
        {policy[2],policy[1],policy[0]}={28'd0,~record,record};
        policy[6]=2; media[0]=1;
        cold=1;
        while (!slot_ready) tick();
        select_slot=1; tick(); select_slot=0;
        while (!ready) tick();
        if (!staged || source!=1 || length!=64 || sent!=64 || minimum!=3)
            $fatal(1,"incorrect staged release");
        start=1; tick(); start=0; #1;
        while (!backup_verdict && !recovery_fault) tick();
        if (!backup_verdict || backup_ok==damage || backup_id!=attempt || backup_source!=2 ||
            backup_image!=rescue_digest[0]) $fatal(1,"wrong recovery response");
        tick();
        if (damage) begin
            repeat (8) tick();
            if (!recovery_fault || failure==0 || app || fetched || writes!=0 ||
                media[0]!=1 || policy[6]!=2) $fatal(1,"corrupt backup accepted");
            $display("PASS: damaged recovery blocked before candidate execution");
            $fflush();
            return;
        end
        if (!recovery_ok || recovery_version!=5) $fatal(1,"missing recovery");
        while (!check_ready && failure==0) tick();
        if (!check_ready || !fetched || !trial) $fatal(1,"missing trial progress");
        repeat (8) begin
            tick();
            if (healthy || confirmed || writes!=0) $fatal(1,"marker authorized update");
        end
        check_ok=approve; check_valid=1; tick(); check_valid=0;
        if (!approve) begin
            repeat (8) tick();
            if (failure!=7 || app || confirmed || writes!=0 || policy[6]!=2 || media[0]!=1)
                $fatal(1,"unhealthy trial published");
            $display("PASS: supervisor declined trial, policy and slot unchanged");
            $fflush();
            return;
        end
        if (!healthy) $fatal(1,"missing health");
        // Test host clock stops at a falling edge through commit and cold reset.
        // This keeps PMP live without running through a permission gap.
        pause=1; commit_req=1; tick(); commit_req=0;
        repeat (100) begin
            if (confirmed) break;
            tick();
        end
        if (!confirmed || minimum!=5 || policy[6]!=1 || writes!=4 || media[0]!=1)
            $fatal(1,"policy publication failed");
        publish=1; tick(); publish=0;
        repeat (6) tick();
        if (!published || media[0]!=2 || !confirmed) $fatal(1,"slot publication failed");
        cold=0; pause=0; tick(); cold=1;
        repeat (30) tick();
        if (minimum!=5 || !slot_ready || !preferred || recovery_ok || app || confirmed)
            $fatal(1,"cold restoration failed");
        $display("PASS: signed recovery, user trial, floor 3 -> 5, slot B and cold restore");
    endtask
    initial begin
        if (update) begin
            install(1,0);
            install(0,1);
            install(0,0);
            $finish;
        end else begin
            boot(1,0,0,1);
            boot(0,0,0,0);
            boot(1,1,0,0);
            boot(0,0,1,0);
            boot(1,0,0,0);
            $display("PASS: managed RoT, A/B staging, signed Ibex execution and revocation");
            $finish;
        end
    end
    initial #2000000000 $fatal(1,"boot timeout");
endmodule
`default_nettype wire
