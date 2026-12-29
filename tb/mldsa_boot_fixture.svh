// SPDX-License-Identifier: Apache-2.0
    logic clk_i=0, cold_ni=0, rst_ni=0, abort_i=0;
    logic storage_valid_i=1, storage_error_i=0;
    logic [67:0] bank0_i={~34'h200000005,34'h200000005}, bank1_i=0;
    logic [1:0] selector_i=2;
    wire [1:0] bank_we_o, selector_data_o;
    wire selector_we_o;
    wire program_ack_i=selector_we_o || |bank_we_o;
    wire [67:0] bank_data_o;
    wire sense_req_o;
    logic sense_valid_i=0, sense_error_i=0, sealed_i=1;
    logic [255:0] primary_i, backup_i;
    logic [1:0] revoked_i=0;
    logic pmp_locked_i=1, wipe_done_i=0;
    wire wipe_req_o, debug_enable_o, rom_enable_o, app_enable_o;
    wire trial_o, healthy_o, confirmed_o;
    logic load_i=0, load_grant_i=1, valid_i=0, last_i=0;
    logic [31:0] words_i, data_i;
    logic [1:0] source_i;
    wire data_ready_o, locked_o;
    logic fetch_i=0;
    logic [31:0] offset_i=0;
    wire fetch_valid_o, denied_o;
    wire [31:0] fetch_data_o;
    logic start_i=0;
    logic [31:0] attempt_i=0, version_i;
    wire start_ready_o, auth_ready_o;
    logic auth_valid_i=0, auth_last_i=0;
    logic [7:0] auth_byte_i;
    logic health_valid_i=0, health_ok_i=1, commit_i=0, recovery_ok_i=1;
    logic [31:0] health_attempt_i, commit_attempt_i, recovery_version_i;
    logic [255:0] recovery_signer_i;
    wire [1:0] lifecycle_o;
    wire [31:0] floor_o;
    wire [3:0] failure_o;
    logic recovery_load_i=0;
    wire recovery_locked_o, recovery_auth_o, recovery_verified_o;
    wire fault_o;
    wire [255:0] pair_signer_o;
    wire [31:0] pair_attempt_o, pair_recovery_version_o;
    logic retire_start_i=0;
    logic [255:0] authority_i=0;
    logic [127:0] device_i=128'h000102030405060708090a0b0c0d0e0f;
    logic [127:0] challenge_i=128'h101112131415161718191a1b1c1d1e1f;
    logic [31:0] media_epoch_i=1;
    wire retire_ready_o, retire_denied_o;
    wire [1:0] verified_retire_o;
    quarc_mldsa_boot #(.AddrBits(5), .VerifyRecovery(Internal), .VerifyRetirement(Internal), .PrimarySources(3'b011)) dut (.*);
    integer fd, cycles=0, writes=0, test_id=0;
    logic [7:0] auth[0:5260], image[0:67];
    logic [415:0] header;
    logic allow=0;
    always #5 clk_i=!clk_i;
    always @(posedge clk_i) begin
        cycles <= cycles+1;
        if ((!Internal || !confirmed_o || !app_enable_o || revoked_i!=0 || fault_o) &&
            {pair_signer_o,pair_attempt_o,pair_recovery_version_o} !== 0)
            $fatal(1,"ungated retirement evidence");
        if (cycles>12000000) $fatal(1,"timeout case %d phase %d",test_id,dut.phase);
        if (bank_we_o[0]) bank0_i <= bank_data_o;
        if (bank_we_o[1]) bank1_i <= bank_data_o;
        if (selector_we_o) selector_i <= selector_data_o;
        if (program_ack_i) writes <= writes+1;
        if (debug_enable_o || (!allow && (app_enable_o || fetch_valid_o || |fetch_data_o)))
            $fatal(1,"unauthorized execution %d",test_id);
        if (app_enable_o && dut.phase != dut.Issued) $fatal(1,"premature release");
        if (app_enable_o && (!locked_o || !pmp_locked_i || fault_o || rom_enable_o))
            $fatal(1,"lost execution lock");
    end
    task automatic tick;
        @(negedge clk_i);
    endtask
    task automatic load_record;
        if ($fread(header,fd)!=52) $fatal(1,"header");
        words_i=header[287:256];
        if (words_i>17 || $fread(image,fd,0,4*words_i)!=4*words_i) $fatal(1,"payload");
        if ($fread(auth,fd)!=5261) $fatal(1,"auth");
    endtask
    task automatic restart(input logic cold);
        rst_ni=0;
        cold_ni=!cold;
        fetch_i=0;
        offset_i=0;
        auth_valid_i=0;
        sense_valid_i=0;
        allow=0;
        tick();
        cold_ni=1;
        rst_ni=1;
        while (!sense_req_o) tick();
        sense_valid_i=1;
        while (!rom_enable_o && !fault_o) tick();
        if (fault_o) $fatal(1,"policy restore %d",failure_o);
    endtask
