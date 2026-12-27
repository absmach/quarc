// SPDX-License-Identifier: Apache-2.0
// Cold restart after each acknowledged write of a 64-word update. Verification,
// health and protected recovery are modeled. The live Ibex fixture checks signatures.
`timescale 1ns/1ps
`default_nettype none
module tb_rot_powercut;
    logic clk=0, cold=0, installing=0, original=0;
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
    wire flush = !installing && retry_flush;
    wire backup = !installing && rescue;
    wire start = installing ? ready && staged : retry_start;
    wire [31:0] attempt = installing ? 1 : tag;
    wire [31:0] result;
    wire valid, denied;
    wire read_en = verifying && reads < 64;
    wire verdict = verifying && checked_words == 64;
    // Word 0 encodes version. Subsequent words distinguish release and rescue.
    function automatic [31:0] image_word(input integer kind, index);
        image_word = index == 0 ? (kind==0 ? 3 : 5) : kind*256 + index;
    endfunction
    always #5 clk=!clk;
    quarc_rot_fallback #(.TimeoutBits(10)) fallback (
        .clk_i(clk), .cold_ni(cold && !installing), .rst_ni(1'b1), .abort_i(1'b0),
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
        .addr_o(slot_addr), .idle_i(1'b1), .done_i(slot_req), .error_i(1'b0),
        .rdata_i(media[slot_addr])
    );
    always_ff @(posedge clk) publishing <= cold && confirmed;
    quarc_rot_image #(.AddrBits(6)) window (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(flush),
        .start_i(backup ? rescue_start : load), .load_grant_i(1'b1),
        .words_i(backup ? 64 : size), .source_i(backup ? 2'd2 : slot),
        .valid_i(backup ? accept : push), .last_i(backup ? loaded == 63 : last),
        .data_i(backup ? image_word(2,loaded) : word_in), .ready_o(accept),
        .locked_o(locked), .fault_o(image_fault), .source_o(source),
        .rom_enable_i(rom), .app_enable_i(app), .read_i(read_en), .fetch_i(1'b0),
        .offset_i(reads), .valid_o(valid), .error_o(denied), .data_o(result)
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
        .health_valid_i(installing && trial), .health_ok_i(1'b1), .health_attempt_i(attempt),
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
            if (valid) begin
                if (result !== image_word(backup ? 2 : source=={1'b0,original} ? 0 : 1, checked_words))
                    $fatal(1,"wrong image word %0d",checked_words);
                if (checked_words==0) version <= result;
                checked_words <= checked_words+1;
            end
            if (denied || image_fault || policy_fault || slot_fault || (!installing && halt))
                $fatal(1,"unexpected storage or boot fault");
            if (app && (checked_words!=64 || version < minimum)) $fatal(1,"unsafe execution");
            if (!installing && (slot_write || policy_write)) $fatal(1,"boot wrote media");
            if (slot_write) begin
                if (slot_addr==0) begin
                    if (!confirmed || minimum!=5 || writes!=70) $fatal(1,"early publication");
                end else if ((slot_addr<=65) == !original || slot_addr>130 || writes>=66)
                    $fatal(1,"wrong slot write");
                media[slot_addr] <= slot_data;
                writes <= writes+1;
            end
            if (policy_write && policy_done) begin
                if (slot_write || writes<66 || writes>69 || (policy_addr==6)!=(writes==69))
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
        cold=0; installing=1; original=old; tick(); writes=0;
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
        cold=0; installing=0; tick(); cold=1;
        for (integer cycles=0; cycles<600 && !app; cycles++) begin
            tick();
        end
        expected=cut<70 ? old : cut==70 ? 2 : !old;
        if (!trial || !app || source!==expected[1:0] || minimum!==(cut<70 ? 3 : 5) ||
            version!==minimum || writes!=cut || confirmed || tag!==(cut==70 ? 2 : 1))
            $fatal(1,"direction %b cut %d source %d floor %d",old,cut,source,minimum);
    endtask
    initial begin
        for (int i=0;i<2;i++)
            for (int j=0;j<=71;j++) cut_after(i[0],j);
        $display("PASS: 144 cold restarts, every write boundary in both directions");
        $finish;
    end
    initial #2000000 $fatal(1,"power-cut timeout at write %d",writes);
endmodule
`default_nettype wire
