// SPDX-License-Identifier: Apache-2.0
// Replay the emulated ROM's stores against the standalone policy block.
`default_nettype none
`timescale 1ns/1ps
module tb_rot_rom;
    logic clk=0, cold_n=0, rst_n=0, start=0, trusted=1;
    logic [31:0] attempt=0, expected, stores[0:11];
`ifdef LIVE_IBEX
    wire wr;
    wire [31:0] addr, data;
    wire [3:0] be;
`else
    logic wr=0;
    logic [31:0] addr, data;
    logic [3:0] be=15;
`endif
    logic [1:0] src;
`ifdef LIVE_IBEX
    wire locked;
    wire [1:0] loaded_source;
    wire [31:0] length;
    logic loading=0, push=0, last=0, changed;
    logic [31:0] word_in, program_words[0:4095];
    wire load_ready;
`else
    wire locked = 1;
    wire [1:0] loaded_source = src;
`endif
    localparam logic [33:0] Record = {2'd2,32'd3};
    wire rom, app, ready, verifying, trial, verdict, signed_ok, key_ok, debug_en;
    wire [3:0] failure;
    wire [31:0] id, version;
    wire [1:0] source;
    wire [255:0] measured, digest;
    always #5 clk=!clk;
    quarc_rom_response bridge (
        .clk_i(clk), .rst_ni(rst_n && cold_n), .rom_enable_i(rom), .verify_ready_i(verifying),
        .write_i(wr), .trusted_master_i(trusted), .addr_i(addr), .data_i(data), .be_i(be),
        .verdict_valid_o(verdict), .signature_ok_o(signed_ok), .key_allowed_o(key_ok),
        .verdict_attempt_o(id), .version_o(version), .verdict_source_o(source),
        .verdict_image_o(digest)
    );
    logic [255:0] measured_mem[0:0];
    initial $readmemh("build/rot-rom.digest", measured_mem);
    assign measured = measured_mem[0];
    quarc_rot_v1 dut (
        .start_i(start), .start_ready_o(ready), .attempt_i(attempt), .source_i(loaded_source),
        .image_i(measured), .ram_locked_i(locked),
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(rst_n), .abort_i(1'b0),
        .storage_valid_i(1'b1), .storage_error_i(1'b0), .program_ack_i(1'b0),
        .bank0_i({~Record,Record}), .bank1_i(68'b0), .selector_i(2'b10),
        .trust_valid_i(1'b1), .pmp_locked_i(1'b1), .wipe_done_i(1'b0),
        .rom_enable_o(rom), .app_enable_o(app), .debug_enable_o(debug_en),
        .verify_ready_o(verifying), .trial_o(trial), .failure_o(failure),
        .verdict_valid_i(verdict), .signature_ok_i(signed_ok), .key_allowed_i(key_ok),
        .verdict_attempt_i(id), .version_i(version), .verdict_source_i(source),
        .verdict_image_i(digest), .health_valid_i(1'b0), .health_ok_i(1'b0),
        .health_attempt_i(32'b0), .commit_i(1'b0), .commit_attempt_i(32'b0),
        .recovery_ok_i(1'b0), .recovery_version_i(32'b0)
    );
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic launch;
        rst_n=0; tick(); rst_n=1;
`ifdef LIVE_IBEX
        loading=1; tick(); loading=0; #1;
        for (int j=0;j<64;j++) begin
            if (!load_ready) $fatal(1,"loader not ready");
            push=1; last=j==63;
            word_in=program_words[j] ^ {31'd0,changed && j==17};
            tick();
        end
        push=0; last=0;
        if (!locked || length!=64 || loaded_source!=src) $fatal(1,"image lock");
`endif
        while (!ready) tick();
        attempt=attempt+1; start=1; tick(); start=0;
        while (!verifying) tick();
    endtask
`ifdef LIVE_IBEX
    wire ram_read, ram_valid, ram_error;
    wire [31:0] ram_word;
    logic corrupt, fetch=0;
    logic [31:0] fetch_offset=0;
    initial $readmemh("build/rot-rom.hex",program_words);
    quarc_rot_image window (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(rst_n), .abort_i(1'b0),
        .start_i(loading), .load_grant_i(1'b1), .words_i(32'd64), .source_i(src),
        .valid_i(push), .last_i(last), .data_i(word_in), .ready_o(load_ready),
        .locked_o(locked), .fault_o(), .words_o(length), .source_o(loaded_source),
        .rom_enable_i(rom), .app_enable_i(app), .read_i(ram_read || fetch),
        .fetch_i(fetch), .offset_i(fetch ? fetch_offset : {20'b0,addr[13:2]}),
        .valid_o(ram_valid), .error_o(ram_error), .data_o(ram_word)
    );
    rot_rom_cpu cpu (
        .update(1'b0), .restoring(1'b0), .damage_backup(1'b0), .backup_digest(256'b0),
        .application(1'b0), .minimum(32'd3), .fetch(), .fetch_offset(), .marker(),
        .protected_map(), .denied_probe(),
        .clk(clk), .run(verifying && rom), .corrupt(corrupt),
        .attempt(attempt), .words(length), .source(loaded_source),
        .digest(measured), .ram_read(ram_read), .ram_valid(ram_valid), .ram_word(ram_word),
        .write(wr), .addr(addr), .data(data), .be(be)
    );
    integer cycles;
    initial begin
        tick(); cold_n=1;
        for (int i=0;i<3;i++) begin
            corrupt=i==1; changed=i==2; src=i[1:0];
            launch();
            cycles=0;
            while (!verdict) begin
                if (app || !verifying || cycles >= 99000000) $fatal(1,"FAIL: ROM timeout");
                tick(); cycles++;
            end
            if (signed_ok !== (i==0) || id !== attempt || digest !== measured)
                $fatal(1,"FAIL: live ROM verdict");
            tick(); tick();
            if (app !== (i==0) || trial !== (i==0) ||
                failure !== (i!=0 ? 6 : 0)) $fatal(1,"FAIL: trial isolation");
            fetch=1; fetch_offset=17; #1;
            if (ram_error !== (i!=0)) $fatal(1,"fetch gate");
            tick(); fetch=0;
            if (ram_valid !== (i==0) || ram_word !== (i==0 ? program_words[17] : 0))
                $fatal(1,"fetch returned incorrect image");
            $display("Ibex bad signature=%b changed image=%b cycles=%0d",corrupt,changed,cycles);
        end
        $display("PASS: live Ibex ROM, private response, Quarc trial gate");
        $finish;
    end
`else
    task automatic send(input integer index);
        if (app || !verifying || verdict) $fatal(1,"FAIL: early decision");
        wr=1; addr=32'h4000_0000+4*((index+1)%12); data=stores[index];
        tick(); wr=0;
    endtask
    task automatic check(input logic allowed);
        if (verdict !== 1 || signed_ok !== allowed) $fatal(1,"FAIL: ROM decision %d",attempt);
        if (allowed && (version !== expected || digest !== measured))
            $fatal(1,"FAIL: metadata mismatch");
        tick();
        if (app !== allowed || trial !== allowed || failure !== (allowed ? 0 : 6))
            $fatal(1,"FAIL: trial %d",attempt);
        tick();
    endtask
    integer fd;
    initial begin
        fd=$fopen("build/rot-rom.vec","r");
        tick(); cold_n=1;
        for (int row=0;row<12;row++) begin
            if ($fscanf(fd,"%x %x",src,expected)!=2) $fatal(1,"FAIL: missing vector");
            for (int n=0;n<12;n++)
                if ($fscanf(fd,"%x",stores[n])!=1) $fatal(1,"FAIL: short record");
            launch();
            for (int i=0;i<12;i++) send(i);
            check(expected!=0);
        end
        $fclose(fd);
        // Reuse the last approved transaction to check the private aperture.
        launch(); send(11); check(0);
        launch(); trusted=0; send(0); trusted=1; check(0);
        launch(); be=3; send(0); be=15; check(0);
        launch(); send(0); send(0); check(0);
        launch(); send(0); send(1); launch(); send(2); check(0);
        launch();
        for (int k=0;k<12;k++) send(k);
        tick();
        if (app || failure !== 6) $fatal(1,"FAIL: stale attempt");
        $display("PASS: RV32 ROM verdict replay, private write ordering and trial isolation");
        $finish;
    end
`endif
    always @(posedge clk) if (cold_n && (debug_en || (rom && app)))
        $fatal(1,"FAIL: isolation");
    initial #4000000000 $fatal(1,"TIMEOUT");
endmodule
`default_nettype wire
