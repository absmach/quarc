// SPDX-License-Identifier: Apache-2.0
// Reference integration only. Retained word arrays model storage.
// +confirm exercises installation, verification and durable acknowledgments.
`timescale 1ns/1ps
`default_nettype none
module tb_rot_boot;
`ifdef QUARC_ROT_STAGING_MACRO
    localparam integer AddrBits = 9;
`else
    localparam integer AddrBits = 6;
`endif
    // Each slot has a length header and reserves the full window capacity.
    localparam integer SlotB = (1 << AddrBits) + 2;
    localparam integer LastWord = SlotB + (1 << AddrBits);
    logic clk=0, cold=0, select_slot=0, start=0, corrupt=0, revoke=0;
    logic [31:0] attempt=0, policy[0:6], media[0:LastWord], payload[0:63];
    logic [255:0] measurement[0:0];
    bit restore_test = $test$plusargs("restore");
`ifdef QUARC_BOOT_OTP
    localparam bit nor_test = 1;
    logic replay_media=0, authorized_commit, saw_replay_fault;
`else
    bit nor_test = $test$plusargs("repair-nor");
`endif
    bit repair_test = $test$plusargs("repair");
    bit update = $test$plusargs("confirm") || $test$plusargs("restore") || $test$plusargs("repair");
    logic restore_mode=0, repair_request=0;
    wire repair_session, repair_flush, repair_install, repair_done, repair_fault;
    wire [31:0] repair_attempt, slot_read;
    wire restoring = restore_mode && !repair_session;
    logic [31:0] old_payload[0:63], saved_policy[0:6], saved_media[0:LastWord];
    logic [255:0] old_digest[0:0];
    wire retry_flush, retry_halt, primary_start, rescue_start, rescue, retry_start;
    wire [31:0] retry_attempt;
    logic [6:0] sent_rescue;
    logic rejected_old, rejected_rescue;
    wire flush = repair_flush || (restoring && retry_flush);
    wire backup_boot = restoring && rescue;
    wire installing = repair_test ? repair_install : update && !restoring;
    wire launch = restoring ? retry_start : start;
    wire [31:0] tag = restoring ? retry_attempt : repair_session ? repair_attempt : attempt;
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
`ifdef QUARC_BOOT_OTP
    wire policy_done, policy_idle, policy_error;
    wire [31:0] policy_read;
    rot_policy_device storage (
        .clk,.cold,.flush,.req(policy_req),.wr(policy_write),.addr(policy_addr),
        .wd(policy_data),.idle(policy_idle),.done(policy_done),.error(policy_error),.rd(policy_read)
    );
`else
    logic policy_done;
    always_ff @(posedge clk) policy_done <= cold && policy_req && !policy_done;
    wire policy_idle=1, policy_error=0;
    wire [31:0] policy_read=policy[policy_addr];
`endif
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
    wire [255:0] expected_digest = backup_boot ? rescue_digest[0] :
        restoring && source == 0 ? old_digest[0] : measurement[0];
    wire rescue_push = backup_boot && accept && sent_rescue < 64;
    wire [31:0] rescue_word = cpu.backup[sent_rescue[5:0]] ^
                              {31'b0,damage_backup && sent_rescue == 33};
`ifdef QUARC_ROT_STAGING_MACRO
    always #20 clk=!clk;
`else
    always #5 clk=!clk;
`endif
    initial begin
        if (update) begin
            $readmemh("build/rot-rom.old",old_payload);
            $readmemh("build/rot-rom.olddigest",old_digest);
            $readmemh("build/rot-rom.release",payload);
            $readmemh("build/rot-rom.releasedigest",measurement);
            $readmemh("build/rot-rom.rescuedigest",rescue_digest);
        end else begin
            $readmemh("build/rot-rom.app",payload);
            $readmemh("build/rot-rom.appdigest",measurement);
        end
    end

    wire spi_idle, spi_done, spi_fault, cs, sck, mosi, miso;
    wire [31:0] spi_read;
    wire slot_done = nor_test ? spi_done : slot_req;
    wire [31:0] retained = nor_test ? spi_read : media[slot_addr];
`ifndef QUARC_COMBINED
    quarc_rot_nor_storage #(.AddrBits(AddrBits)) storage (
        .clk_i(clk), .cold_ni(cold && nor_test), .rst_ni(1'b1), .abort_i(flush || backup_boot),
        .grant_i(installing), .repair_i(repair_install), .req_i(slot_req), .write_i(slot_write),
        .addr_i(slot_addr), .wdata_i(slot_data), .idle_o(spi_idle), .done_o(spi_done),
        .error_o(spi_fault), .rdata_o(spi_read), .cs_no(cs), .sck_o(sck),
        .mosi_o(mosi), .miso_i(miso)
    );
`endif
`ifdef QUARC_ROT_STAGING_MACRO
    rot_nor_device #(.A(2048)) device (
`else
    rot_nor_device #(.A(2048), .Deselect(39.0)) device (
`endif
        .cold(cold && nor_test), .abort_read(policy_error), .cs(cs), .sck(sck), .mosi(mosi), .miso(miso)
    );

    quarc_rot_repair repair (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(1'b0),
        .request_i(repair_request), .grant_i(repair_test), .protected_i(update && !damage_backup),
        .healthy_i(healthy), .source_i(source), .attempt_i(tag), .request_attempt_i(32'd2),
        .slot_req_i(slot_req), .slot_write_i(slot_write), .slot_done_i(slot_done),
        .published_i(published), .slot_addr_i(slot_addr), .slot_rdata_i(retained),
        .slot_rdata_o(slot_read), .next_attempt_o(repair_attempt),
        .session_o(repair_session), .flush_o(repair_flush), .install_o(repair_install),
        .done_o(repair_done), .fault_o(repair_fault)
    );
    quarc_rot_fallback fallback (
        .clk_i(clk), .cold_ni(cold && restoring), .rst_ni(1'b1), .abort_i(1'b0),
        .slot_ready_i(slot_ready), .slot_fault_i(slot_fault), .image_fault_i(image_fault),
        .policy_fault_i(policy_fault), .ready_i(ready), .trial_i(trial), .source_i(source),
        .failure_i(failure), .slot_start_o(primary_start), .rescue_start_o(rescue_start),
        .rescue_o(rescue), .start_o(retry_start), .attempt_o(retry_attempt),
        .flush_o(retry_flush), .halt_o(retry_halt)
    );
    always_ff @(posedge clk) begin
        if (!cold || flush) sent_rescue <= 0;
        else if (rescue_push) sent_rescue <= sent_rescue+1;
        if (!cold) rejected_rescue <= 0;
        else if (backup_boot && verdict && !signed_ok && minimum == 5 && id == 2 &&
                 verdict_source == 2 && digest == rescue_digest[0]) rejected_rescue <= 1;
        if (!cold) rejected_old <= 0;
        else if (restoring && verdict && source == 0 && !signed_ok && minimum == 5)
            rejected_old <= 1;
    end

`ifdef QUARC_COMBINED
    // Recovery may be selected before the protected policy finishes sensing.
    wire combined_fault, stream_ready;
    logic rescue_pending, rescue_issue, reported_fault;
    always_ff @(posedge clk) begin
        rescue_issue <= cold && !flush && rescue_pending && slot_ready;
        reported_fault <= cold && !flush && combined_fault && failure==0;
        if (!cold || flush) rescue_pending <= 0;
        else if (rescue_start) rescue_pending <= 1;
        else if (slot_ready) rescue_pending <= 0;
    end
    assign accept = backup_boot && stream_ready;
    assign take = !backup_boot && stream_ready;
    assign locked = staged;
    assign policy_fault = reported_fault;
    assign image_fault = 0;
    assign slot_fault = 0;
    // Observation only. The NOR top owns selector decoding and the bus.
    assign slot_req = combined.flash_req;
    assign slot_write = combined.flash_write;
    assign slot_addr = combined.address;
    assign slot_data = combined.payload;
    assign spi_done = combined.flash_done;
    assign spi_read = combined.response;
    quarc_rot_boot #(.AddrBits(AddrBits)) combined (
        .grant_i(1'b1), .recovery_i(backup_boot), .install_i(installing),
        .load_i(backup_boot ? rescue_issue : restoring ? primary_start : select_slot),
        .words_i(64), .valid_i(backup_boot ? sent_rescue<64 : sent<64),
        .last_i(backup_boot ? sent_rescue==63 : sent==63),
        .data_i(backup_boot ? rescue_word : payload[sent[5:0]]),
        .publish_i(publish), .published_o(published), .preferred_o(preferred),
        .load_ready_o(slot_ready), .data_ready_o(stream_ready), .staged_o(staged),
        .source_o(source), .length_o(length), .cs_no(cs), .sck_o(sck), .mosi_o(mosi), .miso_i(miso),
        .read_i(read_en || fetch), .fetch_i(fetch), .offset_i(fetch ? offset : {20'b0,addr[13:2]}),
        .valid_o(valid), .denied_o(denied), .data_o(word_out), .fault_o(combined_fault),
`else
    quarc_rot_slots #(.AddrBits(AddrBits)) slots (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(flush || backup_boot),
        .preferred_o(preferred), .ready_o(slot_ready), .fault_o(slot_fault), .start_i(restoring ? primary_start : select_slot),
        .install_i(installing), .grant_i(1'b1), .words_i(64), .valid_i(sent < 64),
        .last_i(sent == 63), .data_i(payload[sent[5:0]]), .ready_data_o(take),
        .wdata_o(slot_data), .published_o(published), .load_o(load), .push_o(push), .last_o(last),
        .words_o(size), .data_o(word_in), .source_o(slot), .load_ready_i(accept),
        .locked_i(locked), .image_fault_i(image_fault), .staged_o(staged),
        .publish_i(publish), .confirmed_i(confirmed), .confirmed_source_i(source),
        .req_o(slot_req), .write_o(slot_write), .addr_o(slot_addr),
        .idle_i(!nor_test || spi_idle), .done_i(slot_done), .error_i(nor_test && spi_fault), .rdata_i(slot_read)
    );
    quarc_rot_image #(.AddrBits(AddrBits)) window (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(flush),
        .start_i(backup_boot ? rescue_start : load), .load_grant_i(1'b1), .words_i(backup_boot ? 64 : size), .source_i(backup_boot ? 2'd2 : slot),
        .valid_i(backup_boot ? rescue_push : push), .last_i(backup_boot ? sent_rescue == 63 : last),
        .data_i(backup_boot ? rescue_word : word_in), .ready_o(accept),
        .locked_o(locked), .fault_o(image_fault), .words_o(length), .source_o(source),
        .rom_enable_i(rom), .app_enable_i(app), .read_i(read_en || fetch),
        .fetch_i(fetch), .offset_i(fetch ? offset : {20'b0,addr[13:2]}),
        .valid_o(valid), .error_o(denied), .data_o(word_out)
    );
    quarc_rot_managed policy_core (
        .fault_o(policy_fault), .ram_locked_i(locked), .source_i(source),
`endif
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(flush),
        .factory_i(1'b0), .factory_grant_i(1'b0), .eligible_i(1'b0),
        .isolated_i(1'b0), .init_start_i(1'b0), .init_floor_i(0),
        .req_o(policy_req), .write_o(policy_write), .addr_o(policy_addr), .wdata_o(policy_data),
        .idle_i(policy_idle), .done_i(policy_done), .error_i(policy_error), .rdata_i(policy_read),
        .trust_valid_i(!recovery_fault), .pmp_locked_i(pmp),
        .wipe_done_i(1'b0), .debug_enable_o(debug_en),
        .rom_enable_o(rom), .app_enable_o(app), .verify_ready_o(verifying),
        .start_ready_o(ready), .trial_o(trial), .floor_o(minimum), .failure_o(failure),
        .start_i(launch), .attempt_i(tag), .image_i(expected_digest),
        .verdict_valid_i(verdict), .signature_ok_i(signed_ok), .key_allowed_i(key_ok),
        .verdict_attempt_i(id), .version_i(version), .verdict_source_i(verdict_source),
        .verdict_image_i(digest), .health_valid_i(health_valid), .health_ok_i(health_ok),
        .health_attempt_i(health_attempt), .healthy_o(healthy), .confirmed_o(confirmed),
        .commit_i(commit_req), .commit_attempt_i(tag),
        .recovery_ok_i(recovery_ok), .recovery_version_i(recovery_version)
    );
    quarc_rom_response bridge (
        .clk_i(clk), .rst_ni(cold && !flush), .rom_enable_i(rom), .verify_ready_i(verifying),
        .write_i(wr && !addr[6]), .trusted_master_i(verifying && !app), .addr_i(addr),
        .data_i(data), .be_i(be), .verdict_valid_o(verdict), .signature_ok_o(signed_ok),
        .key_allowed_o(key_ok), .verdict_attempt_o(id), .version_o(version),
        .verdict_source_o(verdict_source), .verdict_image_o(digest)
    );

    quarc_rom_response #(.Base(32'h4000_0040)) backup_port (
        .clk_i(clk), .rst_ni(cold && !flush), .rom_enable_i(1'b1), .verify_ready_i(recovery_ready),
        .write_i(wr && addr[6]), .trusted_master_i(verifying && !app),
        .addr_i(addr), .data_i(data), .be_i(be), .verdict_valid_o(backup_verdict),
        .signature_ok_o(backup_ok), .key_allowed_o(backup_allowed),
        .verdict_attempt_o(backup_id), .version_o(backup_version),
        .verdict_source_o(backup_source), .verdict_image_o(backup_image)
    );
    quarc_rot_recovery evidence (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(flush),
        .start_i(start && installing), .locked_i(update), .attempt_i(tag),
        .candidate_source_i(source), .recovery_source_i(2'd2), .recovery_image_i(rescue_digest[0]),
        .verdict_valid_i(backup_verdict), .signature_ok_i(backup_ok), .key_allowed_i(backup_allowed),
        .verdict_attempt_i(backup_id), .version_i(backup_version), .verdict_source_i(backup_source),
        .verdict_image_i(backup_image), .ready_o(recovery_ready), .fault_o(recovery_fault),
        .recovery_ok_o(recovery_ok), .recovery_version_o(recovery_version)
    );
    quarc_rot_health monitor (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(flush),
        .trial_i(trial), .progress_i(marker), .attempt_i(tag),
        .check_valid_i(check_valid), .check_ok_i(check_ok), .check_attempt_i(tag),
        .check_ready_o(check_ready), .health_valid_o(health_valid),
        .health_ok_o(health_ok), .health_attempt_o(health_attempt)
    );

    // Start the immutable setup code in Idle. Keep the CPU and its
    // protection registers live through verification, cleanup and MRET.
    logic running;
    // Withdraw the CPU grant in the same cycle as the external fault.
    // The window deliberately discards outstanding replies on revocation.
    wire run = cold && !flush && !revoke && failure == 0 && running;
    always_ff @(posedge clk) running <= cold && !flush && (pause || ((backup_boot ? locked : staged) && (rom || app)));
    rot_rom_cpu #(.Metadata("build/rot-rom.appmeta"), .Code("build/rot-rom.handoff")) cpu (
        .protected_map(protected_map), .denied_probe(denied_probe),
        .clk(clk && !pause), .run(run), .update(update), .restoring(restoring), .damage_backup(damage_backup),
        .backup_digest(rescue_digest[0]), .application(app), .corrupt(corrupt),
        .attempt(tag), .source(source), .words(length), .minimum(minimum),
        .digest(expected_digest), .ram_read(read_en), .ram_valid(valid),
        .ram_word(word_out), .write(wr), .addr(addr), .data(data), .be(be),
        .fetch(fetch), .fetch_offset(offset), .marker(marker)
    );

`ifdef QUARC_BOOT_OTP
    always_ff @(posedge clk) begin
        // Halt holds flush high and drops the clients' live fault outputs.
        if (!cold) saw_replay_fault <= 0;
        else if (replay_media && policy_error && combined_fault) saw_replay_fault <= 1;
        if (cold && replay_media && (app || rom || fetch || marker || confirmed ||
            policy_write || storage.burn || slot_write)) $fatal(1,"replayed policy granted access");
        if (!cold || flush) authorized_commit <= 0;
        else if (commit_req && healthy && recovery_ok && check_ok) authorized_commit <= 1;
    end
`endif
    logic approved, fetched;
    integer wipe_count;

    always_ff @(posedge clk) begin
        if (cold && repair_test && (policy_write || repair_fault)) $fatal(1,"unsafe repair");
        if (restoring && (policy_write || slot_write)) $fatal(1,"boot attempted a write");
        if (!cold || flush) begin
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
                if (installing && !recovery_ok) $fatal(1,"candidate before recovery");
                approved <= signed_ok && key_ok;
            end
            if (take) sent <= sent+1;
            if (slot_write) begin
                if (!installing || slot_addr>LastWord || (slot_addr!=0 && slot_addr<SlotB))
                    $fatal(1,"preferred slot write");
                if (slot_addr==0 && (!confirmed || minimum!=5 || slot_data!=2))
                    $fatal(1,"premature slot publication");
                if (slot_done) media[slot_addr] <= slot_data;
            end
            if (policy_write && policy_done) begin
                if (!pause || !installing || !check_ok || !recovery_ok || app || rom ||
                    policy_addr != 3+writes || writes>=4) $fatal(1,"unsafe policy write");
                writes <= writes+1;
                policy[policy_addr] <= policy_data;
            end
`ifdef QUARC_BOOT_OTP
            if (storage.burn && (!authorized_commit || !pause || !recovery_ok || writes!=3 ||
                !check_ok || confirmed || app || rom)) $fatal(1,"unsafe OTP burn");
            if (!replay_media && policy_fault) $fatal(1,"OTP policy fault");
`else
            if (policy_fault) $fatal(1,"policy fault");
`endif
            if ((slot_fault && !restoring) || image_fault ||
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
        media[1]=0; media[SlotB]=0;
        base=bank ? SlotB : 1;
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
        media[1]=64;
        for (int i=0;i<64;i++) media[2+i]=old_payload[i];
`ifdef QUARC_BOOT_OTP
        device.mem[2048]=32'h0000ffff;
        device.mem[3072]='1;
        for (int i=0;i<65;i++) device.mem[i]=media[i+1];
`endif
        cold=1;
        repeat (10000) begin
            if (slot_ready) break;
            tick();
        end
        if (!slot_ready) $fatal(1,"policy and slot startup timeout, floor=%d",minimum);
        select_slot=1; tick(); select_slot=0;
        repeat (200000) begin
            if (ready) break;
            tick();
        end
        if (!ready || !staged || source!=1 || length!=64 || sent!=64 || minimum!=3)
            $fatal(1,"incorrect staged release");
        $display("Staged slot B at floor 3, verifying recovery and release");
        $fflush();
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
        $display("Verified independent recovery at version 5");
        $fflush();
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
        // Capture the first retained state after the policy selector write,
        // before policy readback and before the independent slot publication.
        while (writes < 4 && failure==0) tick();
        if (writes!=4 || policy[6]!=1 || media[0]!=1 || confirmed)
            $fatal(1,"missing interruption point");
        saved_policy=policy;
        saved_media=media;
        repeat (100) begin
            if (confirmed) break;
            tick();
        end
        if (!confirmed || minimum!=5 || policy[6]!=1 || writes!=4 || media[0]!=1)
            $fatal(1,"policy publication failed");
        publish=1; tick(); publish=0;
`ifdef QUARC_BOOT_OTP
        // Let the one-cycle publish pulse deassert before sampling the
        // combinational duplicate-command detector in the slot controller.
        #1;
        while (!published && !combined_fault) tick();
        if (device.mem[3072]!==32'h0001fffe || storage.otp[1]!=={~32'd5,32'd5})
            $fatal(1,"missing durable publication: journal=%h otp=%h fault=%b",
                   device.mem[3072],storage.otp[1],combined_fault);
`else
        repeat (6) tick();
`endif
        if (!published || media[0]!=2 || !confirmed) $fatal(1,"slot publication failed");
        cold=0; pause=0; tick(); cold=1;
`ifdef QUARC_BOOT_OTP
        while (!slot_ready && !combined_fault) tick();
`else
        repeat (30) tick();
`endif
        if (minimum!=5 || !slot_ready || !preferred || recovery_ok || app || confirmed)
            $fatal(1,"cold restoration failed");
        $display("PASS: signed recovery, user trial, floor 3 -> 5, slot B and cold restore");
        $fflush();
    endtask
    // Replay cold boots from the successful and interrupted storage states.
    task automatic restore(input bit cut, bad_selector, damage, input integer expected);
        cold=0; restore_mode=1; check_ok=0; damage_backup=damage; tick();
        if (cut) begin
            policy=saved_policy;
            media=saved_media;
        end
        if (bad_selector) media[0]=3;
        cold=1;
        while (!marker && !retry_halt) tick();
        if (expected==0) begin
            if (!retry_halt || !rejected_rescue || fetched || app || marker) $fatal(1,"failed rescue ran");
        end else begin
            if (retry_halt || !trial || !fetched || !marker || minimum!=5 || tag!=expected ||
                source!=expected || data!=32'h50+expected || recovery_ok || confirmed)
                $fatal(1,"wrong restored execution");
            if (cut && !bad_selector && !rejected_old) $fatal(1,"missing rollback rejection");
        end
        if (policy[6]!=1 || policy[3]!=5 || media[0]!=(bad_selector ? 3 : cut ? 1 : 2))
            $fatal(1,"boot changed retained state");
        $display("PASS: cut=%b corrupt selector=%b damaged rescue=%b source=%0d halt=%b",
                 cut,bad_selector,damage,source,retry_halt);
        $fflush();
    endtask
    task automatic repair_boot;
        logic [33:0] record;
        // A corrupt preference and no eligible release. Only the protected
        // recovery image can run. Seed the same policy bank used after update.
        record={2'd2,32'd5};
        {saved_policy[5],saved_policy[4],saved_policy[3]}={28'd0,~record,record};
        saved_policy[6]=1;
        saved_media[0]=nor_test ? 1 : 3; saved_media[1]=64; saved_media[SlotB]=0;
        for (int i=0;i<64;i++) saved_media[2+i]=old_payload[i];
        if (nor_test) begin
            // A is below the retained floor. B's selector program was interrupted.
            device.mem[2048]=32'h0000ffff;
            device.mem[3072]=32'haaaafffe;
            for (int i=0;i<65;i++) device.mem[i]=saved_media[i+1];
        end
        restore(1,!nor_test,0,2);
        tick();
        if (!check_ready || tag!=2 || !trial) $fatal(1,"missing rescue progress");
        check_ok=1; check_valid=1; tick(); check_valid=0;
        if (!healthy || repair_session) $fatal(1,"missing healthy recovery");
        repair_request=1; tick(); repair_request=0; #1;
        if (!repair_flush || app || run || slot_write) $fatal(1,"missing repair isolation");
        tick(); check_ok=0;
        while (!slot_ready) tick();
        if (!repair_install || tag!=3 || app || locked || recovery_ok)
            $fatal(1,"stale recovery authorization");
        select_slot=1; tick(); select_slot=0;
        while (!ready) tick();
        if (!staged || source!=1 || length!=64 || sent!=64 || minimum!=5 || media[0]!=saved_media[0])
            $fatal(1,"incorrect repair staging");
        start=1; tick(); start=0;
        while (!check_ready && failure==0) tick();
        if (!trial || !check_ready || !fetched || !recovery_ok || recovery_version!=5 ||
            media[0]!=saved_media[0] || tag!=3) $fatal(1,"repair verification failed");
        check_ok=1; check_valid=1; tick(); check_valid=0;
        if (!healthy) $fatal(1,"unhealthy replacement");
        pause=1; commit_req=1; tick(); commit_req=0;
        repeat (12) tick();
        if (!confirmed || writes!=0 || minimum!=5 || media[0]!=saved_media[0])
            $fatal(1,"unexpected floor change");
        publish=1; tick(); publish=0;
        while (!repair_done && !repair_fault) tick();
        if (nor_test) begin
            if (device.mem[2048]!==32'h0000ffff || device.mem[3072]!==32'h0001fffe ||
                device.mem[1024]!==64) $fatal(1,"wrong persistent journal or length");
            for (int i=0;i<64;i++)
                if (device.mem[1025+i]!==payload[i] || device.mem[1+i]!==old_payload[i])
                    $fatal(1,"wrong physical payload");
        end
        if (!repair_done || !published || media[0]!=2) $fatal(1,"unpublished replacement");
        for (int i=1;i<=65;i++)
            if (media[i]!==saved_media[i]) $fatal(1,"slot A lost");
        pause=0;
        if (nor_test) begin
            // Poison the word model so only the retained SPI device can boot.
            for (int i=1;i<=LastWord;i++) media[i]=0;
        end
        restore(0,0,0,1);
        if (nor_test) $display("PASS: SPI NOR rollback rejection, authenticated repair and retained cold boot");
        $display("PASS: authorized recovery, signed replacement, unchanged floor and normal cold boot");
    endtask
`ifdef QUARC_BOOT_OTP
    task automatic replay_factory;
        // Replay the complete factory F-RAM without changing OTP.
        cold=0; restore_mode=1; tick(); replay_media=1; storage.factory_media(); cold=1;
        repeat (2000) tick();
        if (!cs || !saw_replay_fault || !flush || !retry_halt || storage.otp[1]!=={~32'd5,32'd5})
            $fatal(1,"replay: cs=%b policy=%b boot=%b halt=%b otp=%h failure=%d",
                   cs,policy_error,combined_fault,retry_halt,storage.otp[1],failure);
        $display("PASS: OTP floor rejects stale SPI F-RAM and isolates NOR");
    endtask
`endif
    initial begin
`ifdef QUARC_BOOT_OTP
        if ($test$plusargs("replay-only")) begin
            storage.otp[1]={~32'd5,32'd5};
            device.mem[2048]=32'h0000ffff;
            device.mem[3072]=32'haaaafffe;
            replay_factory();
            $finish;
        end else
`endif
        if (repair_test) begin
            repair_boot();
            $finish;
        end else if (restore_test) begin
            install(0,1);
            restore(0,0,0,1);
`ifdef QUARC_BOOT_OTP
            // A separate retained snapshot immediately before the burn:
            // staged B is present but A remains the signed version 3 release.
            cold=0; tick(); device.mem[3072]='1;
            storage.otp[1]=0;
            cold=1;
            while (!marker && !retry_halt) tick();
            if (!marker || !trial || !fetched || minimum!=3 || source!=0 || tag!=1 ||
                data!=32'h50 || rejected_old) $fatal(1,"pre-burn boot lost A");
            $display("PASS: staged release without OTP append boots signed A");
            $fflush();
            // Restore the journal at the floor/slot boundary. Old signed A
            // must fail even though it remains the preferred firmware.
            cold=0; tick(); storage.otp[1]={~32'd5,32'd5};
            restore(1,0,0,2);
            cold=0; tick(); device.mem[3072]=32'haaaafffe;
            restore(1,0,0,2);
            replay_factory();
`else
            restore(1,1,1,0);
            restore(1,0,0,2);
            restore(1,1,0,2);
`endif
            $finish;
        end else if (update) begin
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
    initial begin repeat (200000000) @(posedge clk); $fatal(1,"boot timeout"); end
endmodule
`default_nettype wire
