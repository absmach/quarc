// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_rot_combined;
    logic clk=0, cold=0, grant=1, rescue=0, factory=0, install=0, load=0, publish=0;
    logic start=0, verdict=0, health=0, commit_req=0, read_req=0, fetch=0, pmp=1, abort_req=0, warm=1, trust=1, bad_last=0;
    logic [31:0] mem[0:6], offset=0, version=5;
    logic [1:0] reply_source=0;
    logic ack=0;
    integer sent=0, writes=0;
    wire ready, take, staged, published, cs, sck, mosi, miso, fault, req, wr;
    wire [2:0] addr;
    wire [31:0] wd, length, word_out, minimum;
    wire [1:0] source;
    wire valid, denied, rom, app, verify, trial, healthy, confirmed, debug_en, can_start;
    wire [3:0] failure;
`ifdef ROT_MAPPED
    localparam integer Words=4;
`else
    localparam integer Words=64;
`endif
    localparam logic [33:0] Record={2'd2,32'd3};
    always #20 clk=!clk;
    rot_nor_device #(.A(2048)) device (
        .cold(cold), .abort_read(1'b0), .cs(cs), .sck(sck), .mosi(mosi), .miso(miso)
    );
`ifdef QUARC_ROT_STAGING_MACRO
    quarc_rot_boot #(.AddrBits(9)) dut (
`else
    quarc_rot_boot dut (
`endif
        .clk_i(clk), .cold_ni(cold), .rst_ni(warm), .abort_i(abort_req),
        .factory_i(factory), .factory_grant_i(factory), .eligible_i(factory),
        .isolated_i(factory), .init_start_i(1'b0), .init_floor_i(3),
        .req_o(req), .write_o(wr), .addr_o(addr), .wdata_o(wd),
        .idle_i(1'b1), .done_i(ack), .error_i(1'b0), .rdata_i(mem[addr]),
        .load_i(load), .recovery_i(rescue), .grant_i(grant), .install_i(install),
        .publish_i(publish), .words_i(Words), .valid_i(sent<Words), .last_i((sent==Words-1) ^ bad_last),
        .data_i((rescue ? 32'h3000 : 32'h2000)+sent), .load_ready_o(ready),
        .data_ready_o(take), .staged_o(staged), .published_o(published),
        .source_o(source), .length_o(length), .cs_no(cs), .sck_o(sck),
        .mosi_o(mosi), .miso_i(miso), .read_i(read_req), .fetch_i(fetch),
        .offset_i(offset), .valid_o(valid), .denied_o(denied), .data_o(word_out),
        .trust_valid_i(trust), .pmp_locked_i(pmp), .wipe_done_i(1'b0),
        .debug_enable_o(debug_en), .rom_enable_o(rom), .app_enable_o(app),
        .start_ready_o(can_start), .verify_ready_o(verify), .trial_o(trial),
        .healthy_o(healthy), .confirmed_o(confirmed), .start_i(start),
        .attempt_i(1), .image_i(256'd1), .verdict_valid_i(verdict),
        .signature_ok_i(1'b1), .key_allowed_i(1'b1), .verdict_attempt_i(1),
        .verdict_source_i(reply_source), .verdict_image_i(256'd1), .version_i(version),
        .health_valid_i(health), .health_ok_i(1'b1), .health_attempt_i(1),
        .commit_i(commit_req), .recovery_ok_i(1'b1), .commit_attempt_i(1),
        .recovery_version_i(5), .floor_o(minimum), .fault_o(fault), .failure_o(failure)
    );
    always @(posedge clk) begin
        ack <= cold && req && !ack;
        if (!cold || abort_req || !warm) begin sent<=0; writes<=0; end
        else begin
            if (take && sent<Words) sent<=sent+1;
            if (wr && ack) begin
                if (!install || rescue || app || rom) $fatal(1,"unauthorized policy write");
                mem[addr]<=wd;
                writes<=writes+1;
            end
            if (debug_en || (app && (!staged || rom || fault || !pmp)) ||
                ((factory || rescue) && !cs)) $fatal(1,"isolation");
            if ((rom || app || can_start || staged || take || valid) &&
                (!grant || !trust || factory || abort_req || !warm || fault)) $fatal(1,"permission");
            if ((trial || healthy || confirmed) && !app) $fatal(1,"status without execution");
        end
    end
    task automatic tick;
        @(negedge clk); #5;
    endtask
    task automatic stage(input bit update_slot, recovery, input integer expected);
        cold=0; install=update_slot; rescue=recovery; factory=0; grant=1; pmp=1;
        tick(); cold=1;
        while (!ready && !fault) tick();
        if (fault || app || valid || can_start) $fatal(1,"session admission");
        load=1; tick(); load=0; #1;
        while (!staged && !fault) tick();
        if (fault || !can_start || !rom || length!==Words || source!==expected[1:0])
            $fatal(1,"stage source %d failure %d",source,failure);
        reply_source=source;
        start=1; tick(); start=0;
        if (!verify) $fatal(1,"missing verifier");
        read_req=1; fetch=1; #1;
        if (!denied || valid) $fatal(1,"early fetch");
        fetch=0;
        for (integer j=0;j<Words;j++) begin
            offset=j; tick();
            if (!valid || word_out!==(expected+1)*4096+j) $fatal(1,"wrong staged word %d",j);
        end
        read_req=0; tick();
    endtask
    task automatic authorize;
        verdict=1; tick(); verdict=0;
        if (!trial || !app || rom || healthy || confirmed) $fatal(1,"missing trial");
        fetch=1; read_req=1; offset=Words-1; tick();
        if (!valid || word_out!==(source+1)*4096+Words-1) $fatal(1,"wrong fetch");
        read_req=0; fetch=0; tick();
        health=1; tick(); health=0;
        if (!healthy || confirmed) $fatal(1,"missing health");
    endtask
    // One rejected request must isolate the session until the next reset.
    task automatic open(input bit update_slot, recovery);
        cold=0; install=update_slot; rescue=recovery; factory=0; grant=1; pmp=1; trust=1;
        tick(); cold=1;
        while (!ready && !fault) tick();
        // Readiness persists, and nothing loads before the request.
        repeat(5) tick();
        if (fault || !ready || take || staged) $fatal(1,"open");
    endtask
    task automatic isolated(input integer id);
        #1; if (!fault) $fatal(1,"misuse %0d accepted",id);
        tick(); load=0; publish=0; start=0; rescue=0; install=0; grant=1; trust=1; factory=0; bad_last=0;
        repeat(3) tick();
        if (!fault || rom || app || ready || staged || take || !cs) $fatal(1,"misuse %0d not latched",id);
    endtask
    task automatic misuse;
        logic [127:0] saved;
        saved={mem[6],mem[2],mem[1],mem[0]};
        open(0,0); rescue=1; isolated(1);               // Source switched mid-session.
        open(0,0); load=1; tick(); isolated(2);         // Second load.
        open(0,1); install=1; load=1; isolated(3);      // Install through recovery.
        open(0,1); publish=1; isolated(4);              // Publish from recovery.
        open(0,1); load=1; tick(); load=0; trust=0; isolated(5);
        open(0,1); bad_last=1; load=1; tick(); load=0; tick(); isolated(6);
        open(0,0); factory=1; load=1; isolated(7);      // Late factory request.
        open(0,0); load=1; tick(); load=0; start=1; tick(); start=0; #1;
        if (verify || app || can_start) $fatal(1,"start before staging");
        // A device that is not Locked reports a fault before any load.
        {mem[2],mem[1],mem[0]}={28'd0,~34'd3,34'd3}; mem[6]=2;
        cold=0; tick(); cold=1;
        while (failure==0) tick();
        if (!fault || rom || app || ready) $fatal(1,"lifecycle fault");
        {mem[2],mem[1],mem[0]}=saved[95:0]; mem[6]=saved[127:96];
        // No permission before loading closes every output without a fault.
        open(0,0); grant=0; #1;
        if (rom || ready || fault) $fatal(1,"idle revocation");
        grant=1;
    endtask
    // Abort or warm reset drops a locked image. The next load must replace it.
    task automatic replace_image(input bit use_abort);
        stage(0,1,2);
        if (use_abort) abort_req=1; else warm=0;
        read_req=1; #1; if (denied) $fatal(1,"denial during reset");
        read_req=0; #1; if (rom || app || staged || valid || fault) $fatal(1,"abort isolation");
        tick(); abort_req=0; warm=1; rescue=0;
        while (!ready && !fault) tick();
        if (fault || staged || length!==0) $fatal(1,"stale window");
        load=1; tick(); load=0; #1;
        while (!staged && !fault) tick();
        if (fault || source!==1 || length!==Words) $fatal(1,"abort reload");
        read_req=1; fetch=0; offset=0; tick();
        if (!valid || word_out!==32'h2000) $fatal(1,"stale image after abort");
        read_req=0; tick();
    endtask
    initial begin
        mem[6]=2;
        {mem[2],mem[1],mem[0]}={28'd0,~Record,Record};
        device.mem[2048]=32'h0000ffff; device.mem[3072]='1;
        device.mem[0]=Words;
        for (int j=0;j<Words;j++) device.mem[j+1]=4096+j;
        factory=1; tick(); cold=1; repeat(12) tick();
        if (!cs || ready || app || rom) $fatal(1,"factory escape");
        stage(0,0,0); reply_source=1; verdict=1; tick(); verdict=0;
        if (!fault || app || failure!=6) $fatal(1,"source mismatch");
        stage(0,1,2); authorize(); grant=0; tick();
        if (!fault || app || !cs) $fatal(1,"recovery revocation");
        stage(1,0,1); authorize();
        if (device.mem[3072]!=='1 || published) $fatal(1,"early switch");
        commit_req=1; tick(); commit_req=0;
        while (!confirmed && !fault) tick();
        if (fault || minimum!=5 || writes!=4) $fatal(1,"commit failed");
        publish=1; tick(); publish=0; #1;
        while (!published && !fault) begin
            if (!confirmed || !staged || !app) $fatal(1,"lost confirmation during switch");
            tick();
        end
        if (!confirmed || !staged || fault || device.mem[3072]!==32'h0001fffe) $fatal(1,"journal");
        stage(0,0,1); authorize();
        if (minimum!==5 || writes!=0) $fatal(1,"lost policy");
        pmp=0; tick();
        if (app || valid || !fault) $fatal(1,"PMP loss");
        device.abort_cut=1; misuse(); replace_image(1); replace_image(0); device.abort_cut=0;
        stage(0,0,1); version=3; verdict=1; tick();
        if (app || !fault || failure!=6) $fatal(1,"rollback");
        $display("PASS: combined factory isolation, recovery, SPI install, policy commit, cold boot, PMP, misuse, abort and rollback");
        $finish;
    end
    initial #10000000 $fatal(1,"combined timeout");
endmodule
`default_nettype wire
