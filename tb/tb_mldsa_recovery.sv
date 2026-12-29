// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_mldsa_recovery;
    localparam bit Internal = 1;
    logic recovery_protected_i=0;
    `include "tb/mldsa_boot_fixture.svh"

    `include "tb/mldsa_pair_fixture.svh"
    task automatic pair(input integer scenario, candidate, rescue);
        test_id=scenario;
        restart(0);
        if (recovery_verified_o || writes!=0 || floor_o!=5) $fatal(1,"stale state");
        attempt_i++;
        recovery_protected_i=0;
        recovery_ok_i=scenario!=10;
        recovery_signer_i=scenario==10 ? 0 : backup_i;
        stage(candidate,0);
        if (start_ready_o) $fatal(1,"missing recovery");
        stage(rescue,1);
        if (start_ready_o || !locked_o || !recovery_locked_o) $fatal(1,"unprotected");
        recovery_protected_i=1;
        #1;
        if (!start_ready_o) $fatal(1,"start");
        start_i=1;
        fetch_i=1;
        tick();
        start_i=0;
        recovery_version_i='1;
        version_i=0;
        if (scenario!=1) authenticate(rescue,1,scenario==3);
        while (!fault_o && !auth_ready_o) tick();
        if (scenario<=6) begin
            if (!fault_o || recovery_verified_o || writes!=0) $fatal(1,"bad recovery %d",scenario);
        end else begin
            authenticate(candidate,0,scenario==7);
            allow=scenario!=7;
            while (!trial_o && !fault_o) tick();
            if (scenario==7) begin
                if (!fault_o || failure_o!=6) $fatal(1,"candidate");
            end else begin
                if (!trial_o || !recovery_verified_o) $fatal(1,"trial %d",scenario);
                tick();
                if (!fetch_valid_o || fetch_data_o!==32'h03020100) $fatal(1,"fetch");
                if (scenario==8) begin
                    recovery_protected_i=0;
                    #1;
                    if (!fault_o || app_enable_o || fetch_valid_o || recovery_verified_o)
                        $fatal(1,"protection loss");
                    tick();
                end else begin
                    health_attempt_i=attempt_i;
                    health_valid_i=1;
                    tick();
                    health_valid_i=0;
                    if (!healthy_o || writes!=0) $fatal(1,"health");
                    commit_attempt_i=attempt_i;
                    commit_i=1;
                    tick();
                    commit_i=0;
                    while (!confirmed_o && !fault_o) tick();
                    if (scenario==9) begin
                        if (!fault_o || failure_o!=8 || writes!=0 || selector_i!=2 || bank0_i[31:0]!=5)
                            $fatal(1,"stale recovery");
                    end else if (!confirmed_o || floor_o!=6 || writes!=2)
                        $fatal(1,"publication");
                end
            end
        end
        $display("recovery case %d stored floor %d writes %d",scenario,selector_i==2 ? bank0_i[31:0] : bank1_i[31:0],writes);
    endtask
    initial begin
        fd=$fopen("tb/vectors/mldsa-boot.bin","rb");
        if (!fd || $fread(primary_i,fd)!=32 || $fread(backup_i,fd)!=32) $fatal(1,"anchors");
        repeat(3) tick();
        pair(1,0,3); // same source
        pair(2,1,3); // changed recovery payload
        pair(3,1,3); // changed recovery signature
        pair(4,1,2); // primary disallowed on source 2
        pair(5,1,3); // short recovery packet
        revoked_i=1;
        pair(6,1,3); // retired recovery key
        revoked_i=0;
        restart(1);
        pair(7,1,3); // bad candidate after approved recovery
        pair(8,1,3); // lost protection during trial
        pair(9,3,1); // recovery v6 cannot cover v8
        pair(10,1,3); // recovery v8 covers v6, external approval low
        if ({pair_signer_o,pair_attempt_o,pair_recovery_version_o} !== 0)
            $fatal(1,"mixed signers authorized retirement");
        $fclose(fd);
        $display("PASS ML-DSA recovery authentication and floor publication");
        $finish;
    end
endmodule
`default_nettype wire
