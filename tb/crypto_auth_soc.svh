// SPDX-License-Identifier: Apache-2.0
// Test-only authority pins. The public stream has no provisioning path.
    logic [7:0] proof [0:5292];
    integer generations=0;
    initial begin
        integer fd;
        fd=$fopen("build/soc-request.bin","rb");
        if (!fd || $fread(proof,fd)!=5293) $fatal(1,"authority fixture");
        $fclose(fd);
        for (int n=0;n<32;n++) sign_anchor[255-8*n-:8]=proof[n];
        for (int n=0;n<24;n++) sign_nonce[191-8*n-:8]=n[7:0];
        for (int n=0;n<16;n++) sign_payload[127-8*n-:8]=n[7:0];
        sign_sealed=1;
    end
    always @(posedge clk) begin
        if (dut.u_bus.signing_service.service.generate_start) generations <= generations+1;
        if (!sign_valid && (sign_byte!==0 || sign_last)) $fatal(1,"response leak");
        if (!dut.u_bus.authority_grant &&
            {sign_challenge,sign_ready,sign_valid,sign_proof_ready,sign_done} !== '0)
            $fatal(1,"public response without authority grant");
        if ((sign_ready || sign_valid || sign_proof_ready || sign_done || |sign_challenge) &&
            (!dut.confirmed || dut.policy_state!=2 || !sign_access || transition || abort_req))
            $fatal(1,"unauthorized signer");
    end

    task automatic auth_proof(input logic [63:0] serial);
        sign_access=1;
        @(negedge clk);
        while (!sign_ready && !sign_fault) @(negedge clk);
        if (sign_fault || sign_challenge!=={sign_nonce,serial}) $fatal(1,"challenge %d",serial);
        sign_request=1;
        @(negedge clk); sign_request=0;
        for (int n=0;n<5261;n++) begin
            sign_proof=proof[n+32]; sign_proof_last=n==5260; sign_proof_valid=1;
            while (!sign_proof_ready && !sign_fault) @(negedge clk);
            if (sign_fault) $fatal(1,"proof transfer");
            @(negedge clk);
        end
        sign_proof_valid=0; sign_proof_last=0;
    endtask

    task automatic exercise_signer;
        integer fd;
        sign_access=1;
        @(negedge clk);
        if (!sign_fault || sign_ready || |sign_challenge) $fatal(1,"early grant");
        target=2; transition=1;
        @(negedge clk); transition=0;
        wait(dut.u_bus.lc_done);
        @(negedge clk);
        if (dut.policy_state!=2 || !sign_fault || sign_ready) $fatal(1,"stale grant");
        sign_access=0; @(negedge clk);
        auth_proof(1);
        if ($test$plusargs("retire")) begin
            // Consume only the public key. Revoke with the first verified
            // signature byte stalled and the private binding still nonzero.
            sign_accept=1;
            for (int n=0;n<1952;n++) begin
                while (!sign_valid && !sign_fault) @(negedge clk);
                if (sign_fault || sign_last) $fatal(1,"public key transfer");
                @(negedge clk);
            end
            sign_accept=0;
            while (!sign_valid && !sign_fault) @(negedge clk);
            if (!sign_valid || !dut.u_bus.signing_service.service.signature_valid ||
                !dut.u_bus.signing_service.service.key_valid)
                $fatal(1,"no live key");
            sign_revoke=1; #1;
            if (!sign_fault || sign_valid || sign_last || sign_byte!==0 ||
                dut.u_bus.signing_binding !== {sign_nonce,64'd1} ||
                |sign_challenge || dut.u_bus.signing_service.service.key_valid)
                $fatal(1,"retirement did not isolate the slot");
            @(negedge clk); sign_revoke=0; sign_access=0;
            while (!sign_wiped) @(negedge clk);
            for (int n=0;n<4032;n++)
                if (dut.u_bus.signing_service.service.signer.slot.sk[n]!==0)
                    $fatal(1,"incomplete retirement wipe");
            sign_access=1; @(negedge clk);
            if (!sign_fault || sign_ready || |sign_challenge) $fatal(1,"retirement lost");
            $display("PASS authenticated SoC live-key retirement and wipe");
            return;
        end
        fd=$fopen("build/soc-response.bin","wb");
        if (!fd) $fatal(1,"response file");
        for (int n=0;n<5261;n++) begin
            while (!sign_valid && !sign_fault) @(negedge clk);
            if (sign_fault || sign_last!==(n==5260)) $fatal(1,"response byte %d",n);
            $fwrite(fd,"%c",sign_byte);
            sign_accept=1;
            @(negedge clk); sign_accept=0;
        end
        $fclose(fd);
        while (!sign_done && !sign_fault) @(negedge clk);
        if (!sign_done || !sign_wiped || generations!=1) $fatal(1,"cleanup");
        sign_access=0; @(negedge clk);

        // Submit the same signed proof under a fresh challenge.
        auth_proof(2);
        while (!sign_fault && !sign_valid) @(negedge clk);
        if (!sign_fault || generations!=1) $fatal(1,"replay");
        sign_access=0; @(negedge clk);
        sign_access=1; @(negedge clk);
        if (sign_challenge!=={sign_nonce,64'd3}) $fatal(1,"missing challenge");
        abort_req=1; #1;
        if (|sign_challenge || sign_ready) $fatal(1,"abort exposure");
        @(negedge clk); abort_req=0;
        wait(dut.confirmed);
        @(negedge clk);
        if (|sign_challenge || !sign_fault) $fatal(1,"resumed interrupted grant");
        sign_access=0; @(negedge clk); sign_access=1; @(negedge clk);
        if (sign_challenge!=={sign_nonce,64'd4}) $fatal(1,"warm replay");
        sign_anchor[0]=!sign_anchor[0]; #1;
        if (|sign_challenge || sign_ready || !sign_fault) $fatal(1,"changed anchor");
        @(negedge clk); sign_anchor[0]=!sign_anchor[0]; sign_access=0;
        @(negedge clk); sign_access=1; @(negedge clk);
        if (sign_ready || !sign_fault || |sign_challenge) $fatal(1,"retired authority");
        $display("PASS authenticated Crypto SoC, Locked signing, replay, abort and retirement");
    endtask
