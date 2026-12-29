// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_mldsa_boot;
    localparam bit Internal = 0;
    logic recovery_protected_i=0;
    `include "tb/mldsa_boot_fixture.svh"
    task automatic boot(input integer scenario,input logic success);
        test_id=scenario;
        restart(0);
        attempt_i=attempt_i+1;
        words_i=header[287:256];
        version_i=header[319:288]+(scenario==3 ? 1 : 0);
        source_i=scenario==4 ? 1 : header[321:320];
        load_i=1;
        tick();
        load_i=0;
        #1;
        valid_i=1;
        for (integer n=0;n<words_i;n++) begin
            data_i={image[n*4+3],image[n*4+2],image[n*4+1],image[n*4]};
            if (scenario==1 && n==0) data_i ^= 1;
            last_i=n==words_i-1;
            if (!data_ready_o) $fatal(1,"loader");
            tick();
        end
        valid_i=0;
        last_i=0;
        while (!start_ready_o) tick();
        fetch_i=1;
        start_i=1;
        tick();
        if (!denied_o || fetch_valid_o) $fatal(1,"early fetch");
        start_i=0;
        version_i=32'hdeadbeef;
        source_i=3;
        words_i=0;
        while (!auth_ready_o && !fault_o) tick();
        if (fault_o) $fatal(1,"start %d",failure_o);
        if (dut.digest !== header[255:0] && scenario!=1) $fatal(1,"digest %d",scenario);
        if (scenario==1 && dut.digest==header[255:0]) $fatal(1,"mutation not measured");
        for (integer n=0;n<5261;n++) begin
            auth_byte_i=auth[n];
            if (scenario==2 && n==1952) auth_byte_i ^= 1;
            auth_last_i=n==5260 || scenario==5;
            if (n%127==0) begin auth_valid_i=0; tick(); end
            auth_valid_i=1;
            while (!auth_ready_o && !fault_o) tick();
            if (fault_o) $fatal(1,"unexpected fault during auth");
            tick();
            if (scenario==5) n=5261;
        end
        auth_valid_i=0;
        auth_last_i=0;
        if (scenario==6) begin
            abort_i=1;
            tick();
            abort_i=0;
            repeat(8) tick();
            if (trial_o || fetch_valid_o || locked_o) $fatal(1,"abort");
        end else begin
            allow=success;
            while (!trial_o && !fault_o) tick();
            if (trial_o!==success || fault_o===success)
                $fatal(1,"wrong result %d failure %d",scenario,failure_o);
            if (success) begin
                tick();
                if (!fetch_valid_o || fetch_data_o!==32'h03020100) $fatal(1,"first fetch");
                offset_i=header[287:256];
                tick();
                if (!denied_o || fetch_valid_o) $fatal(1,"extent");
            end else if (failure_o!=6 && scenario!=5) $fatal(1,"unexpected failure %d",failure_o);
        end
        fetch_i=0;
        $display("boot case %d trial %b failure %d",scenario,trial_o,failure_o);
    endtask
    task automatic confirm_candidate;
        health_attempt_i=attempt_i;
        health_valid_i=1;
        tick();
        health_valid_i=0;
        if (!healthy_o || writes!=0) $fatal(1,"health");
        commit_attempt_i=attempt_i;
        recovery_version_i=6;
        commit_i=1;
        tick();
        commit_i=0;
    endtask
    initial begin
        fd=$fopen("tb/vectors/mldsa-boot.bin","rb");
        if (!fd || $fread(primary_i,fd)!=32 || $fread(backup_i,fd)!=32) $fatal(1,"anchors");
        recovery_signer_i=backup_i;
        repeat (3) tick();
        load_record();
        // An independent installation with a different provisioned key.
        primary_i[0]=!primary_i[0];
        boot(15,0);
        primary_i[0]=!primary_i[0];
        restart(1);
        boot(0,1);
        pmp_locked_i=0;
        #1;
        if (app_enable_o) $fatal(1,"PMP");
        tick();
        pmp_locked_i=1;
        boot(1,0); // modified RAM payload
        boot(2,0); // modified signature
        boot(3,0); // substituted version
        boot(4,0); // substituted source
        boot(5,0); // truncated authentication
        boot(6,0); // abort while computing
        revoked_i=1;
        boot(7,0); // revoked primary
        load_record();
        boot(8,1); // surviving backup
        recovery_signer_i=primary_i;
        confirm_candidate();
        if (!fault_o || failure_o!=8 || writes!=0 || app_enable_o)
            $fatal(1,"revoked recovery signer accepted");
        recovery_signer_i=backup_i;
        boot(14,1);
        confirm_candidate();
        while (!confirmed_o && !fault_o) tick();
        if (!confirmed_o || floor_o!=6 || writes!=2) $fatal(1,"commit");
        // New cold session with both test signers enabled. Preserve storage.
        revoked_i=0;
        restart(1);
        if (floor_o!=6) $fatal(1,"lost floor");
        $fclose(fd);
        fd=$fopen("tb/vectors/mldsa-boot.bin","rb");
        if ($fseek(fd,64,0)!=0) $fatal(1,"seek");
        load_record();
        boot(9,0); // correctly signed obsolete image
        load_record();
        load_record();
        boot(10,0); // disallowed primary source
        load_record();
        boot(11,1); // exact hash block
        load_record();
        boot(12,1); // second hash block
        revoked_i=1;
        #1;
        if (app_enable_o || !fault_o) $fatal(1,"trust loss");
        revoked_i=0;
        load_record();
        boot(13,0); // signed for a different target
        if (writes!=2) $fatal(1,"unexpected publication");
        $fclose(fd);
        $display("PASS ML-DSA boot, execution, role, revocation and rollback");
        $finish;
    end
endmodule
`default_nettype wire
