// SPDX-License-Identifier: Apache-2.0
// Replay two independent emulated ROM results into one boot attempt.
`timescale 1ns/1ps
`default_nettype none
module tb_rot_update;
    logic clk=0, rst_n=0, start=0, health=0, commit_req=0, locked=1;
    logic [31:0] attempt=1, release_words[0:11], recovery_words[0:11];
    logic [255:0] measurement[0:0];
    wire [255:0] digest=measurement[0];
    logic [31:0] address, payload[0:1];
    logic [1:0] wr=0;
    wire ready, app, rom, verifying, trial, healthy, confirmed;
    wire [3:0] reason;
    wire recovery_ready, recovery_ok, recovery_fault;
    wire [31:0] recovery_version, minimum;
    wire [1:0] verdict, signed_ok, key_ok;
    wire [31:0] id[0:1], version[0:1];
    wire [1:0] source[0:1];
    wire [255:0] image[0:1];
    always #5 clk=!clk;
    for (genvar i=0;i<2;i++) begin : ports
        quarc_rom_response bridge (
            .clk_i(clk), .rst_ni(rst_n), .rom_enable_i(rom),
            .verify_ready_i(i==0 ? verifying : recovery_ready),
            .write_i(wr[i]), .trusted_master_i(1'b1),
            .addr_i(address), .data_i(payload[i]), .be_i(4'hf),
            .verdict_valid_o(verdict[i]), .signature_ok_o(signed_ok[i]),
            .key_allowed_o(key_ok[i]), .verdict_attempt_o(id[i]), .version_o(version[i]),
            .verdict_source_o(source[i]), .verdict_image_o(image[i])
        );
    end
    quarc_rot_recovery evidence (
        .clk_i(clk), .cold_ni(rst_n), .rst_ni(rst_n), .abort_i(1'b0),
        .start_i(start), .locked_i(locked), .attempt_i(attempt),
        .candidate_source_i(2'd0), .recovery_source_i(2'd2), .recovery_image_i(digest),
        .verdict_valid_i(verdict[1]), .signature_ok_i(signed_ok[1]), .key_allowed_i(key_ok[1]),
        .verdict_attempt_i(id[1]), .version_i(version[1]), .verdict_source_i(source[1]),
        .verdict_image_i(image[1]), .ready_o(recovery_ready), .fault_o(recovery_fault),
        .recovery_ok_o(recovery_ok), .recovery_version_o(recovery_version)
    );

    logic [31:0] mem[0:6];
    wire valid, error, ack, sel_we, req, write;
    wire [67:0] b0,b1,record;
    wire [1:0] sel, next_sel, we;
    wire [2:0] addr;
    wire [31:0] wd;
    quarc_policy_nvm nvm (
        .clk_i(clk), .cold_ni(rst_n), .rst_ni(rst_n), .abort_i(1'b0),
        .storage_valid_o(valid), .storage_error_o(error), .program_ack_o(ack),
        .bank0_o(b0), .bank1_o(b1), .selector_o(sel), .bank_we_i(we),
        .selector_data_i(next_sel), .selector_we_i(sel_we), .bank_data_i(record),
        .req_o(req), .write_o(write), .addr_o(addr), .wdata_o(wd),
        .idle_i(1'b1), .done_i(req), .error_i(1'b0), .rdata_i(mem[addr])
    );
    quarc_rot_v1 policy (
        .clk_i(clk), .cold_ni(rst_n), .rst_ni(rst_n), .abort_i(1'b0),
        .storage_valid_i(valid), .storage_error_i(error), .program_ack_i(ack),
        .bank0_i(b0), .bank1_i(b1), .selector_i(sel),
        .bank_we_o(we), .bank_data_o(record), .selector_we_o(sel_we),
        .selector_data_o(next_sel), .trust_valid_i(!recovery_fault),
        .pmp_locked_i(1'b1), .ram_locked_i(locked), .wipe_done_i(1'b0),
        .start_ready_o(ready), .app_enable_o(app), .rom_enable_o(rom),
        .confirmed_o(confirmed), .trial_o(trial), .healthy_o(healthy),
        .verify_ready_o(verifying), .start_i(start), .attempt_i(attempt),
        .source_i(2'd0), .image_i(digest), .verdict_valid_i(verdict[0]),
        .signature_ok_i(signed_ok[0]), .key_allowed_i(key_ok[0]),
        .verdict_attempt_i(id[0]), .verdict_source_i(source[0]),
        .verdict_image_i(image[0]), .version_i(version[0]),
        .health_valid_i(health), .health_ok_i(1'b1), .health_attempt_i(attempt),
        .commit_i(commit_req), .commit_attempt_i(attempt), .recovery_ok_i(recovery_ok),
        .recovery_version_i(recovery_version), .floor_o(minimum),
        .failure_o(reason), .wipe_req_o(), .debug_enable_o(), .lifecycle_o()
    );
    integer writes=0;
    always @(posedge clk) if (write) begin
        if (!recovery_ok || app || rom || confirmed || recovery_version!=5)
            $fatal(1,"unsafe publication");
        writes <= writes+1;
        mem[addr] <= wd;
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic reboot(input integer floor);
        rst_n=0; tick(); locked=1; rst_n=1;
        while (!ready) tick();
        if (minimum!==floor || app || confirmed || recovery_ok) $fatal(1,"cold recovery");
    endtask
    task automatic load(input integer fd, input logic backup);
        integer src, expected, word_value;
        if ($fscanf(fd,"%x %x",src,expected)!=2) $fatal(1,"missing vector");
        for (integer n=0;n<12;n++) begin
            if ($fscanf(fd,"%x",word_value)!=1) $fatal(1,"short vector");
            if (backup) recovery_words[n]=word_value;
            else release_words[n]=word_value;
        end
    endtask
    task automatic run_case(input integer mode);
        reboot(3);
        start=1; tick(); start=0; #1;
        if (!verifying || !recovery_ready) $fatal(1,"missing verification window");
        for (integer n=0;n<12;n++) begin
            address=32'h40000000+4*((n+1)%12);
            wr=3; payload[0]=release_words[n]; payload[1]=recovery_words[n];
            if (mode==1 && n==0) payload[1]=32'd2;
            if (mode==2 && n==1) payload[1]=0;
            if (mode==3 && n==3) payload[1]=~payload[1];
            if (mode==4 && n==2) payload[1]=4;
            tick();
        end
        wr=0; tick();
        if (mode==1 || mode==2 || mode==3 || mode==6) begin
            if (!recovery_fault || app || recovery_ok) $fatal(1,"bad recovery accepted");
        end else begin
            if (!app || !trial || !recovery_ok) $fatal(1,"missing trial");
            health=1; tick(); health=0;
            if (!healthy) $fatal(1,"missing health");
            if (mode==5) locked=0;
            commit_req=1; tick(); commit_req=0;
        end
        repeat (20) tick();
        if (mode==0) begin
            if (!confirmed || !app || minimum!=5 || writes!=4) $fatal(1,"update failed");
        end else if (app || confirmed || writes!=0 || reason==0 || mem[6]!=2)
            $fatal(1,"failed update changed policy");
    endtask
    integer r, b;
    localparam [33:0] InitialRecord={2'd2,32'd3};
    initial begin
        $readmemh("build/rot-rom.digest",measurement);
        {mem[2],mem[1],mem[0]}={28'b0,~InitialRecord,InitialRecord};
        mem[6]=2;
        r=$fopen("build/rot-rom.vec","r"); load(r,0); $fclose(r);
        b=$fopen("build/rot-recovery.vec","r"); load(b,1);
        for (integer mode=1;mode<=5;mode++) run_case(mode);
        load(b,1); $fclose(b); run_case(6);
        b=$fopen("build/rot-recovery.vec","r"); load(b,1); $fclose(b);
        run_case(0); reboot(5);
        $display("PASS: signed candidate and recovery, failed commitments isolated, new floor survived reset");
        $finish;
    end
    initial #100000 $fatal(1,"timeout");
endmodule
`default_nettype wire
