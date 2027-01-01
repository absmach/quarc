// SPDX-License-Identifier: Apache-2.0
// Test-only deterministic words before the signer's private conditioner.
// Keep the independent TRNG health monitor and transfer timing active.
    logic [31:0] sign_raw_count=0;
    integer sign_cycles=0;
    always @(posedge clk)
        rma_poll_q <= dut.policy_state==3 && dut.data_req && dut.data_gnt &&
                      !dut.data_we && dut.data_addr==32'h10000900;
    always @(negedge clk) force dut.u_bus.signing_raw_word = sign_raw_count;
    always @(posedge clk) begin
        sign_cycles <= sign_cycles+1;
        if (dut.u_bus.signing_raw_valid && dut.u_bus.signing_raw_ready)
            sign_raw_count <= sign_raw_count+1;
        if (sign_timeout) $fatal(1,"sign watchdog");
        if ((sign_key_valid || sign_valid || sign_generate_ready || sign_ready) &&
            (!dut.confirmed || dut.policy_state!=2 || dut.u_bus.lc_state!=2 ||
             transition || !access_ok || abort_req))
            $fatal(1,"sign authorization");
        if (!sign_valid && (sign_byte!==0 || sign_last)) $fatal(1,"sign leak");
        if (dut.u_bus.lc_done && dut.policy_state==3 && !sign_wiped)
            $fatal(1,"early RMA completion");
    end

    task automatic check_signing_slot_erased;
        for (integer n=0;n<4032;n++)
            if (dut.u_bus.signing_service.signer.slot.sk[n]!==0) $fatal(1,"key residue");
    endtask

    task automatic revoke_policy;
        if (!sign_key_valid || !dut.u_bus.slot_valid || !dut.store_ready)
            $fatal(1,"missing live keys");
        force dut.selector = 2'b00;
        #1;
        if ({dut.store_ready, dut.u_bus.kem_sel, dut.u_bus.session_valid,
             sign_key_valid, sign_ready, sign_generate_ready, sign_valid,
             sign_message_ready, sign_byte, sign_pk_byte} !== '0)
            $fatal(1,"policy revocation delayed");
        @(negedge clk);
        if (!dut.store_fault) $fatal(1,"missing policy fault");
        release dut.selector;
        repeat (8192) @(negedge clk);
        if (!dut.store_fault || !sign_wiped || dut.u_bus.slot_valid || sign_key_valid)
            $fatal(1,"policy fault cleanup");
        check_signing_slot_erased();
        $display("PASS live policy revocation and signing slot erasure");
    endtask

    task automatic exercise_signer;
        integer fd, started;
        if (dut.policy_state!=1 || sign_generate_ready) $fatal(1,"Provisioning");
        target=2;
        transition=1;
        @(negedge clk); transition=0;
        wait(dut.u_bus.lc_done);
        @(negedge clk);
        if (dut.policy_state!=2 || !dut.u_bus.slot_valid) $fatal(1,"Locked");
        // Withdraw access from a signer that is ready, so the denial is real.
        while (!sign_generate_ready && !sign_fault) @(negedge clk);
        sign_access=0;
        #1;
        if (sign_generate_ready) $fatal(1,"no access");
        sign_generate=1;
        repeat (8) @(negedge clk);
        sign_generate=0;
        if (sign_generate_ready || sign_key_valid || sign_raw_count!=0) $fatal(1,"denied generation started");
        sign_access=1;
        while (!sign_generate_ready && !sign_fault) @(negedge clk);
        if (sign_fault) $fatal(1,"startup");
        started=sign_cycles;
        sign_generate=1;
        @(negedge clk); sign_generate=0;
        while (!sign_key_valid && !sign_fault) @(negedge clk);
        if (sign_fault || sign_raw_count!=64) $fatal(1,"sign keygen");
        $display("sign generation %d cycles",sign_cycles-started);
        if ($test$plusargs("policy_fault")) begin
            revoke_policy();
            return;
        end
`ifdef QUARC_REGISTER_FETCH
        fd=$fopen("build/crypto-sign-soc-fetch.bin","wb");
`elsif QUARC_SIGN_LANE_XOF
        fd=$fopen("build/crypto-sign-soc-lane.bin","wb");
`else
        fd=$fopen("build/crypto-sign-soc.bin","wb");
`endif
        if (!fd) $fatal(1,"file");
        for (integer n=0;n<1952;n++) begin
            sign_pk_addr=n[10:0];
            @(negedge clk);
            $fwrite(fd,"%c",sign_pk_byte);
        end
        sign_grant=0;
        @(negedge clk);
        if (sign_ready) $fatal(1,"no sign permission");
        sign_grant=1;
        @(negedge clk);
        if (!sign_ready) $fatal(1,"not ready");
        started=sign_cycles;
        sign_request=1;
        @(negedge clk); sign_request=0;
        for (integer n=0;n<16;n++) begin
            while (!sign_message_ready && !sign_fault) @(negedge clk);
            if (sign_fault) $fatal(1,"message");
            sign_message=n[7:0]; sign_message_valid=1; sign_message_last=n==15;
            @(negedge clk); sign_message_valid=0;
        end
        while (!sign_valid && !sign_fault) @(negedge clk);
        if (sign_fault) $fatal(1,"verification");
        $display("verified signature ready %d cycles",sign_cycles-started);
        sign_accept=1;
        for (integer n=0;n<3309;n++) begin
            while (!sign_valid && !sign_fault) @(negedge clk);
            if (sign_fault || sign_last!==(n==3308)) $fatal(1,"signature framing");
            $fwrite(fd,"%c",sign_byte);
            @(negedge clk);
        end
        sign_accept=0;
        $fclose(fd);
        wait(sign_ready);
        @(negedge clk);
        if (starts!=1 || !dut.u_bus.slot_valid || irq) $fatal(1,"KEM interference");
        // Enter RMA while the signer is waiting for the next message.
        sign_request=1;
        @(negedge clk); sign_request=0;
        while (!sign_message_ready && !sign_fault) @(negedge clk);
        if (sign_fault) $fatal(1,"second request");
        target=3;
        transition=1;
        #1;
        if (sign_key_valid || sign_valid || sign_ready || sign_message_ready || sign_pk_byte!==0)
            $fatal(1,"transition leak");
        @(negedge clk); transition=0;
        wait(dut.u_bus.lc_done);
        @(negedge clk);
        if (dut.policy_state!=3 || !sign_wiped || dut.u_bus.slot_valid ||
            sign_key_valid || sign_generate_ready) $fatal(1,"RMA cleanup");
        check_signing_slot_erased();
        $display("PASS combined Crypto Ibex PMP, APB KEM, Locked signing and RMA wipe");
    endtask
