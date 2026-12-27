// SPDX-License-Identifier: Apache-2.0
// Cold restart after each acknowledged write of a 64-word update. Verification,
// independent diagnostics and protected recovery are modeled. The live Ibex fixture checks signatures.
`timescale 1ns/1ps
`default_nettype none
module tb_rot_powercut;
    logic clk=0, cold=0, normal_install=0, original=0;
    logic repair_case=0, repair_request=0;
    logic drop_selector=0;
    wire repair_session, repair_flush, repair_install, repair_fault, repair_done;
    wire [31:0] repair_attempt, slot_read;
    wire installing = normal_install || repair_install;
    logic [31:0] media[0:130], policy[0:6];
    integer writes=0, sent, loaded, reads, checked_words;
    logic [31:0] version;
    wire slot_ready, slot_fault, staged, load, push, last, accept, locked, image_fault;
    wire slot_req, slot_write, policy_req, policy_write, policy_fault, take;
    wire [31:0] slot_addr, slot_data, size, word_in, minimum, policy_data;
    wire [2:0] policy_addr;
    logic policy_done;
    wire [1:0] slot, source;
    wire rom, app, ready, verifying, trial, healthy, confirmed;
    wire [3:0] failure;
    wire slot_start, rescue_start, rescue, retry_start, retry_flush, halt;
    wire [31:0] tag;
    wire flush = repair_flush || (!normal_install && !repair_session && retry_flush);
    wire backup = !normal_install && !repair_session && rescue;
    wire start = installing ? ready && staged : retry_start;
    wire [31:0] attempt = normal_install ? 1 : repair_session ? repair_attempt : tag;
    wire [31:0] result;
    wire valid, denied;
    wire read_en = verifying && reads < 64;
    wire verdict = verifying && checked_words == 64;
    // Word 0 encodes version. Subsequent words distinguish release and rescue.
    function automatic [31:0] image_word(input integer kind, index);
        image_word = index == 0 ? (kind==0 ? 3 : 5) : kind*256 + index;
    endfunction
    always #5 clk=!clk;
    wire published, flash_idle, flash_done, flash_fault, launch, erase, program_word, atomic_sel, bank;
    wire [31:0] flash_read, offset, program_data;
    logic reply, erasing, programming, selecting, target_bank;
    logic [31:0] physical_addr, payload;
    quarc_rot_flash #(.AddrBits(6)) flash (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(flush || backup),
        .grant_i(installing), .repair_i(repair_install),
        .req_i(slot_req), .write_i(slot_write), .addr_i(slot_addr), .wdata_i(slot_data),
        .idle_o(flash_idle), .done_o(flash_done), .error_o(flash_fault), .rdata_o(flash_read),
        .launch_o(launch), .erase_o(erase), .program_o(program_word), .selector_o(atomic_sel),
        .bank_o(bank), .offset_o(offset), .data_o(program_data),
        .idle_i(!reply), .done_i(reply), .error_i(1'b0), .data_i(media[physical_addr])
    );
    always_ff @(posedge clk) begin
        reply <= launch;
        if (launch) begin
            erasing <= erase;
            programming <= program_word;
            selecting <= atomic_sel;
            target_bank <= bank;
            physical_addr <= atomic_sel ? 0 : (bank ? 66 : 1) + offset;
            payload <= program_data;
        end
    end
    wire diagnostic, health_valid, health_ok;
    wire [31:0] diagnostic_tag, health_tag;
    wire [1:0] diagnostic_source;
    logic test_result;
    logic [31:0] result_tag;
    logic [1:0] result_source;
    always_ff @(posedge clk) begin
        test_result <= diagnostic;
        result_tag <= diagnostic_tag;
        result_source <= diagnostic_source;
    end
    quarc_rot_supervisor supervisor (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(flush),
        .trial_i(trial), .progress_i(trial && valid && result==version), .protected_i(locked), .alert_i(denied),
        .attempt_i(attempt), .source_i(source), .test_o(diagnostic),
        .test_attempt_o(diagnostic_tag), .test_source_o(diagnostic_source),
        .result_i(test_result), .passed_i(checked_words==64 && version>=minimum),
        .result_attempt_i(result_tag), .result_source_i(result_source),
        .health_valid_o(health_valid), .health_ok_o(health_ok), .health_attempt_o(health_tag)
    );
    quarc_rot_repair #(.TimeoutBits(10)) repair (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(1'b0),
        .request_i(repair_request), .grant_i(repair_case), .protected_i(1'b1),
        .healthy_i(healthy), .source_i(source), .attempt_i(attempt), .request_attempt_i(32'd2),
        .slot_req_i(slot_req), .slot_write_i(slot_write), .slot_done_i(flash_done),
        .published_i(published), .slot_addr_i(slot_addr), .slot_rdata_i(flash_read),
        .slot_rdata_o(slot_read), .next_attempt_o(repair_attempt),
        .session_o(repair_session), .flush_o(repair_flush), .install_o(repair_install),
        .done_o(repair_done), .fault_o(repair_fault)
    );
    quarc_rot_fallback #(.TimeoutBits(10)) fallback (
        .clk_i(clk), .cold_ni(cold && !normal_install && !repair_session), .rst_ni(1'b1), .abort_i(1'b0),
        .slot_ready_i(slot_ready), .slot_fault_i(slot_fault), .image_fault_i(image_fault),
        .policy_fault_i(policy_fault), .ready_i(ready), .trial_i(trial), .source_i(source),
        .failure_i(failure), .slot_start_o(slot_start), .rescue_start_o(rescue_start),
        .rescue_o(rescue), .start_o(retry_start), .attempt_o(tag),
        .flush_o(retry_flush), .halt_o(halt)
    );
    logic begin_install, publishing;
    always_ff @(posedge clk) begin_install <= cold && installing && slot_ready && !begin_install;
    quarc_rot_slots #(.AddrBits(6)) slots (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(flush || backup),
        .ready_o(slot_ready), .fault_o(slot_fault), .start_i(installing ? begin_install : slot_start),
        .install_i(installing), .grant_i(1'b1), .words_i(64), .valid_i(sent < 64),
        .last_i(sent == 63), .data_i(image_word(1,sent)), .ready_data_o(take),
        .wdata_o(slot_data), .load_o(load), .push_o(push), .last_o(last),
        .words_o(size), .data_o(word_in), .source_o(slot), .load_ready_i(accept),
        .locked_i(locked), .image_fault_i(image_fault), .staged_o(staged),
        .publish_i(installing && confirmed && !publishing), .confirmed_i(confirmed),
        .confirmed_source_i(source), .req_o(slot_req), .write_o(slot_write),
        .addr_o(slot_addr), .idle_i(flash_idle), .done_i(flash_done), .error_i(flash_fault),
        .published_o(published), .rdata_i(slot_read)
    );
    always_ff @(posedge clk) publishing <= cold && confirmed;
    quarc_rot_image #(.AddrBits(6)) window (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(flush),
        .start_i(backup ? rescue_start : load), .load_grant_i(1'b1),
        .words_i(backup ? 64 : size), .source_i(backup ? 2'd2 : slot),
        .valid_i(backup ? accept : push), .last_i(backup ? loaded == 63 : last),
        .data_i(backup ? image_word(2,loaded) : word_in), .ready_o(accept),
        .locked_o(locked), .fault_o(image_fault), .source_o(source),
        .rom_enable_i(rom), .app_enable_i(app), .read_i(read_en || trial), .fetch_i(trial),
        .offset_i(trial ? 0 : reads), .valid_o(valid), .error_o(denied), .data_o(result)
    );
    quarc_rot_managed policy_core (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(flush),
        .factory_i(1'b0), .factory_grant_i(1'b0), .eligible_i(1'b0),
        .isolated_i(1'b0), .init_start_i(1'b0), .init_floor_i(0),
        .req_o(policy_req), .write_o(policy_write), .addr_o(policy_addr), .wdata_o(policy_data),
        .idle_i(1'b1), .done_i(policy_done), .error_i(1'b0), .rdata_i(policy[policy_addr]),
        .fault_o(policy_fault), .trust_valid_i(1'b1), .pmp_locked_i(1'b1),
        .ram_locked_i(locked), .wipe_done_i(1'b0), .rom_enable_o(rom), .app_enable_o(app),
        .verify_ready_o(verifying), .start_ready_o(ready), .trial_o(trial),
        .floor_o(minimum), .failure_o(failure), .start_i(start), .attempt_i(attempt),
        .source_i(source), .image_i(256'd1), .verdict_valid_i(verdict),
        .signature_ok_i(1'b1), .key_allowed_i(1'b1), .verdict_attempt_i(attempt),
        .version_i(version), .verdict_source_i(source), .verdict_image_i(256'd1),
        .health_valid_i(health_valid), .health_ok_i(health_ok), .health_attempt_i(health_tag),
        .healthy_o(healthy), .confirmed_o(confirmed), .commit_i(installing && healthy),
        .commit_attempt_i(attempt), .recovery_ok_i(installing), .recovery_version_i(32'd5)
    );
    always @(posedge clk) begin
        policy_done <= cold && !flush && policy_req && !policy_done;
        if (!cold || flush) begin
            sent <= 0; loaded <= 0; reads <= 0; checked_words <= 0; version <= 0;
        end else begin
            if (take) sent <= sent+1;
            if (backup && accept) loaded <= loaded+1;
            if (read_en) reads <= reads+1;
            if (valid && !app) begin
                if (result !== image_word(backup ? 2 : source=={1'b0,original} ? 0 : 1, checked_words))
                    $fatal(1,"wrong image word %0d",checked_words);
                if (checked_words==0) version <= result;
                checked_words <= checked_words+1;
            end
            if (denied || image_fault || policy_fault || repair_fault ||
                (slot_fault && (installing || !repair_case)) || (!installing && halt))
                $fatal(1,"unexpected storage or boot fault");
            if (app && (checked_words!=64 || version < minimum)) $fatal(1,"unsafe execution");
            if (!installing && (slot_write || policy_write)) $fatal(1,"boot wrote media");
            if (slot_write && flash_done) begin
                if (slot_addr==0) begin
                    if (!confirmed || minimum!=5 || writes!=(repair_case ? 66 : 70)) $fatal(1,"early publication");
                end else if ((slot_addr<=65) == !original || slot_addr>130 || writes>=66)
                    $fatal(1,"wrong slot write");
                if (physical_addr!==slot_addr || !(erasing ^ programming))
                    $fatal(1,"wrong physical command");
                if (erasing) begin
                    if (target_bank==original || selecting || writes!=0) $fatal(1,"wrong erase");
                    for (int k=0;k<=64;k++) media[physical_addr+k] <= '1;
                end else if (selecting) begin
                    if (!drop_selector) media[0] <= payload;
                end else media[physical_addr] <= media[physical_addr] & payload;
                writes <= writes+1;
            end
            if (policy_write && policy_done) begin
                if (repair_case || slot_write || writes<66 || writes>69 || (policy_addr==6)!=(writes==69))
                    $fatal(1,"policy write ordering");
                policy[policy_addr] <= policy_data;
                writes <= writes+1;
            end
        end
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic cut_after(input bit old, input integer cut);
        integer base, bank, expected;
        logic [33:0] record;
        cold=0; normal_install=1; original=old; tick(); writes=0;
        base=old ? 66 : 1;
        bank=old ? 3 : 0;
        media[0]=old ? 2 : 1;
        media[base]=64;
        for (int i=0;i<64;i++) media[base+1+i]=image_word(0,i);
        record={2'd2,32'd3};
        {policy[bank+2],policy[bank+1],policy[bank]}={28'd0,~record,record};
        policy[6]=old ? 1 : 2;
        cold=1;
        while (writes < cut) tick();
        cold=0; normal_install=0; tick(); cold=1;
        for (integer cycles=0; cycles<600 && !app; cycles++) begin
            tick();
        end
        expected=cut<70 ? old : cut==70 ? 2 : !old;
        if (!trial || !app || source!==expected[1:0] || minimum!==(cut<70 ? 3 : 5) ||
            version!==minimum || writes!=cut || confirmed || tag!==(cut==70 ? 2 : 1))
            $fatal(1,"direction %b cut %d source %d floor %d",old,cut,source,minimum);
    endtask
    task automatic repair_cut(input integer selector, cut, input bit drop, torn);
        integer base, expected;
        logic [33:0] record;
        cold=0; drop_selector=drop; repair_case=1; original=selector==2; tick(); writes=0;
        record={2'd2,32'd5};
        {policy[2],policy[1],policy[0]}={28'd0,~record,record};
        policy[6]=2;
        for (int k=1;k<=130;k++) media[k]=0;
        media[0]=selector;
        base=original ? 66 : 1;
        media[base]=64;
        for (int i=0;i<64;i++) media[base+1+i]=image_word(0,i);
        cold=1;
        while (!healthy) tick();
        if (!backup || attempt!=2 || writes!=0 || minimum!=5) $fatal(1,"missing rescue");
        repair_request=1; tick(); repair_request=0; tick();
        if (!repair_install || attempt!=3 || app || locked) $fatal(1,"repair transition");
        while (writes<cut) tick();
        if (torn) begin
            // Interrupt an accepted operation before its durable reply.
            while (!(reply && (erasing || programming))) tick();
            if (selecting) begin
                if (cut!=66) $fatal(1,"unexpected selector change");
                // Atomic old value. The acknowledged sweep covers the new value.
            end else begin
                if (target_bank==original || physical_addr!=slot_addr) $fatal(1,"torn active write");
                if (erasing) begin
                    if (cut!=0) $fatal(1,"late erase");
                    for (int k=0;k<=64;k+=2) media[physical_addr+k]='1;
                end else media[physical_addr] &= payload | 32'haaaa_aaaa;
            end
        end
        if (media[base]!==64) $fatal(1,"original header changed");
        for (int i=0;i<64;i++)
            if (media[base+1+i]!==image_word(0,i)) $fatal(1,"original payload changed");
        if (media[0]!=(cut==67 && !drop ? (original ? 1 : 2) : selector))
            $fatal(1,"bad repair selector");
        if (drop) begin
            while (!flash_done) tick();
            tick();
            if (slot_fault!==1 || published!==0 || repair_done!==0)
                $fatal(1,"dropped selector write escaped readback");
        end
        cold=0; tick(); cold=1;
        for (integer cycles=0; cycles<600 && !app; cycles++) tick();
        expected=cut==67 && !drop ? !original : 2;
        if (!trial || !app || minimum!==5 || version!==5 || source!==expected[1:0] ||
            writes!=cut || repair_session || repair_done || tag!==(cut==67 && !drop ? 1 : 2))
            $fatal(1,"repair selector %d cut %d source %d floor %d",selector,cut,source,minimum);
    endtask
    initial begin
        for (int i=0;i<2;i++)
            for (int j=0;j<=71;j++) cut_after(i[0],j);
        $display("PASS: 144 cold restarts, every write boundary in both directions");
        for (int i=1;i<=3;i++)
            for (int j=0;j<=67;j++) repair_cut(i,j,0,0);
        $display("PASS: 204 repair restarts, preferred A, preferred B and corrupt selector");
        for (int i=1;i<=3;i++) repair_cut(i,67,1,0);
        $display("PASS: 3 dropped selector writes rejected, recovery still boots");
        for (int i=1;i<=3;i++)
            for (int j=0;j<67;j++) repair_cut(i,j,0,1);
        $display("PASS: 201 interrupted flash operations before durable reply");
        $finish;
    end
    initial #12000000 $fatal(1,"power-cut timeout at write %d",writes);
endmodule
`default_nettype wire
