// SPDX-License-Identifier: Apache-2.0
// One protected device, from blank anchor storage to a cold boot after retirement.
`timescale 1ns/1ps
`default_nettype none
module tb_mldsa_rotation;
    localparam bit Internal = 1;
    wire recovery_protected_i;
    `include "tb/mldsa_boot_fixture.svh"
    `include "tb/mldsa_pair_fixture.svh"

    logic maintenance=0, sensed=0, ack=0, submit=0;
    logic [2:0] owner=0;
    logic [255:0] primary, backup;
    logic freeze=0;
    wire capture, grant, guard_failed;
    wire [1:0] retire_target;
    wire [255:0] evidence;
    wire [31:0] rescue_version;
    wire isolate, enable, launch, retired, failed;
    wire [255:0] payload;
    wire [4:0] op;
    wire req, ready, done, fault;
    wire factory = owner==2;
    // Protected policy sensing and media lock survive boot-client reset.
    quarc_rot_freeze guard (
        .clk_i,.cold_ni,.rst_ni(1'b1),.abort_i,.freeze_i(freeze),.media_idle_i(1'b1),
        .media_error_i(1'b0),.media_epoch_i,.write_i(3'd0),.write_o(),
        .verified_retire_i(verified_retire_o),.done_i(retired),.fault_i(failed),
        .protected_o(recovery_protected_i),.capture_o(capture),.grant_o(grant),
        .failed_o(guard_failed),.retire_o(retire_target)
    );
    quarc_rot_maintenance supervisor (
        .clk_i,.cold_ni,.rst_ni(1'b1),.abort_i,.capture_i(capture),.grant_i(grant),
        .isolated_i(!rst_ni),.protected_i(recovery_protected_i),.attempt_i,
        .media_epoch_i,.retire_i(retire_target),.policy_valid_i(storage_valid_i && !storage_error_i),
        .lifecycle_i(bank0_i[33:32]),.floor_i(bank0_i[31:0]),.confirmed_floor_i(floor_o),
        .pair_signer_i(pair_signer_o),.pair_attempt_i(pair_attempt_o),
        .pair_recovery_version_i(pair_recovery_version_o),
        .sense_valid_i(sense_valid_i || sensed),.sense_error_i,.sealed_i,.primary_i,.backup_i,.revoked_i,
        .storage_ready_i(ready),.storage_done_i(done),.storage_fault_i(fault),
        .isolate_o(isolate),.enable_o(enable),.start_o(launch),.done_o(retired),.fault_o(failed),
        .signer_o(evidence),.recovery_version_o(rescue_version)
    );
    quarc_rot_storage storage (
        .clk_i,.cold_ni,.rst_ni(maintenance || enable),.abort_i,
        .request_i(enable ? 3'd4 : owner),.isolated_i(!rst_ni),.factory_grant_i(factory),
        .prerequisites_ok_i(1'b1),.retire_grant_i(enable),.start_i(submit || launch),
        .new_primary_i(primary),.new_backup_i(backup),.retire_i(retire_target),
        .policy_valid_i(1'b1),.lifecycle_i(factory ? 2'd0 : 2'd2),.floor_i(bank0_i[31:0]),
        .release_ok_i(|evidence),.recovery_ok_i(|evidence),
        .signer_i(evidence),.recovery_signer_i(evidence),
        .release_version_i(bank0_i[31:0]),.recovery_version_i(rescue_version),
        .sense_req_o(req),.sense_valid_i(sensed),.sense_error_i,
        .sealed_i,.primary_i,.backup_i,.revoked_i,.program_ack_i(ack),
        .program_o(op),.data_o(payload),.ready_o(ready),.done_o(done),.fault_o(fault),
        .trust_valid_o(),.key_allowed_o(),.recovery_key_allowed_o()
    );
    logic rejected_primary;
    always @(posedge clk_i) begin
        if (!rst_ni) rejected_primary <= 0;
        else if (dut.verdict && !dut.checking_rescue)
            rejected_primary <= dut.verified && dut.signer == primary_i && dut.role_ok && !dut.allowed;
        if ((maintenance || enable) && (rst_ni || app_enable_o || rom_enable_o || fetch_valid_o))
            $fatal(1,"boot active during maintenance");
        if (|op && (!(maintenance || enable) || !req || !sensed || fault))
            $fatal(1,"unqualified write");
    end

    task automatic session(input logic [2:0] mode);
        rst_ni=0; sense_valid_i=0; allow=0; fetch_i=0;
        maintenance=0; sensed=0; owner=mode; tick();
        cold_ni=1; maintenance=1;
        repeat(3) tick();
        if (!req) $fatal(1,"no protected sense");
        sensed=1; tick();
    endtask
    task automatic begin_job;
        if (!ready || fault) $fatal(1,"maintenance denied");
        submit=1; tick(); submit=0; #1;
    endtask
    task automatic program_field(input logic [4:0] expected);
        if (op!==expected) $fatal(1,"expected %d, got %d",expected,op);
        if ((expected==1 && payload!==primary) || (expected==2 && payload!==backup))
            $fatal(1,"wrong identity programmed");
        ack=1; tick(); ack=0;
        case (expected)
            1: primary_i=primary;
            2: backup_i=backup;
            4: sealed_i=1;
            8: revoked_i=revoked_i | 1;
            default: $fatal(1,"invalid operation");
        endcase
        tick();
    endtask

    task automatic boot_pair(input integer candidate, input logic permitted);
        maintenance=0; sensed=0; owner=0;
        restart(1);
        attempt_i++;
        freeze=1; tick(); freeze=0; #1;
        if (!recovery_protected_i) $fatal(1,"media lock");
        recovery_ok_i=0; recovery_signer_i=0;
        stage(candidate,0);
        stage(2,1); // Separate version-7 recovery image under the backup key.
        #1;
        if (!start_ready_o) $fatal(1,"not ready");
        start_i=1; tick(); start_i=0;
        version_i='1; recovery_version_i=0;
        authenticate(2,1,0);
        authenticate(candidate,0,0);
        allow=permitted;
        while (!trial_o && !fault_o) tick();
        if (!permitted) begin
            if (!fault_o || failure_o!=6 || app_enable_o || !rejected_primary)
                $fatal(1,"revoked signed image did not fail on authorization");
            return;
        end
        if (!trial_o || !recovery_verified_o) $fatal(1,"trial");
        health_attempt_i=attempt_i; health_valid_i=1; tick(); health_valid_i=0;
        if (!healthy_o) $fatal(1,"health");
        commit_attempt_i=attempt_i; commit_i=1; tick(); commit_i=0;
        while (!confirmed_o && !fault_o) tick();
        if (!confirmed_o || floor_o!=5 || writes!=0) $fatal(1,"confirmation");
    endtask

    task automatic authorize(input logic expected);
        integer proof_fd;
        proof_fd=$fopen("tb/vectors/mldsa-retire.bin","rb");
        if (!proof_fd || $fread(authority_i,proof_fd)!=32 || $fread(auth,proof_fd)!=5261)
            $fatal(1,"QMR1 fixture");
        $fclose(proof_fd);
        #1;
        if (!retire_ready_o || grant) $fatal(1,"job readiness");
        retire_start_i=1; tick(); retire_start_i=0;
        for (integer n=0;n<5261;n++) begin
            auth_valid_i=1; auth_byte_i=auth[n]; auth_last_i=n==5260;
            while (!auth_ready_o && !retire_denied_o) tick();
            if (retire_denied_o) $fatal(1,"proof framing");
            tick();
        end
        auth_valid_i=0; auth_last_i=0;
        while (!capture && !retire_denied_o && !fault_o) tick();
        if (fault_o || guard_failed || capture!==expected || grant!==expected ||
            retire_denied_o===expected || (expected && retire_target!=1))
            $fatal(1,"retirement signature %b",expected);
        tick();
    endtask
    initial begin
        // Reverse vector key order so the backup covers release and recovery.
        fd=$fopen("tb/vectors/mldsa-boot.bin","rb");
        if (!fd || $fread(backup,fd)!=32 || $fread(primary,fd)!=32) $fatal(1,"vectors");
        sealed_i=0; primary_i=0; backup_i=0;
        repeat(3) tick();
        session(2); begin_job();
        program_field(1);
        cold_ni=0; tick(); // Durable first field. Resume only the missing fields.
        session(2); begin_job();
        program_field(2); program_field(4);
        if (!done || fault || !sealed_i) $fatal(1,"seal");
        cold_ni=0; tick(); session(2);
        if (ready || |op) $fatal(1,"sealed factory reopened");

        // An authentic request for a different challenge must fail.
        challenge_i[0]=0;
        boot_pair(0,1);
        authorize(0);
        if (isolate || enable || |op) $fatal(1,"replayed job");
        challenge_i[0]=1; attempt_i=0;
        boot_pair(0,1);
        if (pair_signer_o!==backup || pair_attempt_o!==attempt_i || pair_recovery_version_o!=7)
            $fatal(1,"missing verified signer");
        authorize(1);
        if (!isolate || enable || failed) $fatal(1,"isolation request");
        rst_ni=0; sense_valid_i=0; allow=0; tick();
        repeat(3) tick();
        if (!req || failed) $fatal(1,"missing fresh sense");
        sensed=1; tick();
        if (!launch || evidence!==backup) $fatal(1,"retirement denied");
        tick(); program_field(8);
        if (!retired || failed || fault || revoked_i!=1) $fatal(1,"retirement");
        tick();
        if (enable || |evidence || failed) $fatal(1,"job retained");
        boot_pair(1,0); // Authentic version 6, retired primary.
        boot_pair(0,1); // Same version-5 release still works with its recovery image.
        if (pair_signer_o!==0 || revoked_i!=1) $fatal(1,"second retirement");
        $fclose(fd);
        $display("PASS ML-DSA provision, verified survivor, primary retirement and cold restart");
        $finish;
    end
endmodule
`default_nettype wire
