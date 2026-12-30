// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns/1ps
module tb_ulx3s_crypto;
    logic clk = 0;
    wire [2:0] led;
    always #20 clk = !clk;
    ulx3s_crypto dut (.clk_25mhz(clk), .led(led));
    // Simulation only. The physical board exposes no session comparison.
    wire [255:0] session = dut.soc.u_bus.session0 ^ dut.soc.u_bus.session1;
    logic [255:0] first;
    integer reports = 0;
`ifdef QUARC_CRYPTO_RETAIN
    integer recovered = 0, pending_cycles = 0;
    logic rebooted = 0;
    always @(posedge clk) begin
        if (dut.soc.service_pending) pending_cycles <= pending_cycles + 1;
        else pending_cycles <= 0;
        if (dut.soc.warm_reset_i) rebooted <= 1;
        if (dut.soc.u_bus.u_kem.recovering) begin
            if (dut.soc.u_bus.u_kem.commit || dut.soc.u_bus.u_kem.start)
                $fatal(1,"restore confused with service operation");
            if (dut.soc.u_bus.u_kem.finished) recovered <= recovered + 1;
        end
    end
    localparam integer RawExpected = 192;
`elsif QUARC_CRYPTO_SIGN
    // The additional Provisioned-to-Locked transition starts a third batch.
    localparam integer RawExpected = 192;
`else
    localparam integer RawExpected = 128;
`endif
`ifdef QUARC_CRYPTO_DRBG
    // Count handshakes only. The lab image exposes no generator data.
    integer raw_words = 0, delivered = 0;
    always @(posedge clk) begin
        if (dut.soc.u_bus.raw_valid && dut.soc.u_bus.raw_ready)
            raw_words <= raw_words + 1;
        if (dut.soc.u_bus.kem_valid && dut.soc.u_bus.kem_ready) begin
            if (!dut.soc.u_bus.private_random.instantiated || dut.soc.u_bus.kem_fail)
                $fatal(1,"private output without a healthy generator");
            delivered <= delivered + 1;
        end
    end
`endif
    always @(posedge clk) begin
        if (dut.enable && dut.ready && dut.write_bus && dut.addr == 12) begin
            if (dut.err || !dut.irq) $fatal(1,"invalid clear");
            if (reports == 1) begin
                if (!dut.soc.u_bus.session_valid || session == 0 || $isunknown(session))
                    $fatal(1,"missing encapsulated session");
                first <= session;
            end
            if (reports == 2 && (!dut.soc.u_bus.session_valid || session !== first))
                $fatal(1,"private session mismatch");
            reports <= reports + 1;
        end
    end
`ifdef QUARC_CRYPTO_RETAIN
    // Keep ownership live while checking the independent wipe paths.
    initial if ($test$plusargs("rma") || $test$plusargs("alarm") || $test$plusargs("scrub_error")) begin
        wait (rebooted && recovered == 2 && dut.enable && dut.addr == 16);
        @(negedge clk);
        force dut.ready = 0;
        if (!dut.soc.u_bus.slot_valid) $fatal(1,"missing restored key");
        if ($test$plusargs("rma")) begin
            force dut.soc.lc_target = 3;
            force dut.soc.lc_transition = 1;
            @(negedge clk);
            release dut.soc.lc_transition;
            release dut.soc.lc_target;
            wait (dut.soc.u_bus.lc_wipe);
            if (dut.soc.policy_state !== 3) $fatal(1,"RMA before publication");
        end else force dut.soc.u_bus.kem_fail = 1;
        @(negedge clk);
        if ($test$plusargs("scrub_error")) begin
            wait (dut.soc.u_bus.u_kem.slots.retained.read_en);
            @(negedge clk);
            // Both copies must be checked regardless of the active bank.
            dut.soc.u_bus.u_kem.slots.retained.share1.mem[543] = 1;
            dut.soc.u_bus.u_kem.slots.retained.share1.mem[1087] = 1;
            repeat (4100) begin
                @(negedge clk);
                if (dut.soc.u_bus.retention_done || dut.soc.u_bus.slot_valid ||
                    dut.soc.u_bus.session_valid || dut.soc.u_bus.lc_done)
                    $fatal(1,"false completion during failed wipe");
            end
            if (!dut.storage_fault || dut.grant || led != 3'b100 || dut.soc.rst_n)
                $fatal(1,"storage fault isolation");
            $display("PASS: retained readback fault revokes platform grant and blocks wipe ack");
            $finish;
        end
        while (!dut.soc.u_bus.retention_done) begin
            if (dut.soc.u_bus.slot_valid || dut.soc.u_bus.session_valid ||
                dut.soc.u_bus.lc_done || dut.irq) $fatal(1,"exposure during wipe");
            @(negedge clk);
        end
        check_erased();
        if ($test$plusargs("rma")) begin
            wait (!dut.soc.u_bus.lc_wipe);
            if (!dut.soc.u_bus.lc_done) $fatal(1,"missing RMA completion");
        end
        if (!dut.grant || dut.soc.u_bus.u_kem.slots.retained.occupied)
            $fatal(1,"wipe failed under live grant");
        $display("PASS: retained slot wipe under live grant");
        $finish;
    end
    task automatic check_erased;
        for (integer n=0;n<3808;n++)
            if ({dut.soc.u_bus.u_kem.slots.slots.bank0.mem[n],
                 dut.soc.u_bus.u_kem.slots.slots.bank1.mem[n]} !== 64'b0)
                $fatal(1,"volatile key survived wipe");
        for (integer n=0;n<1088;n++)
            if ({dut.soc.u_bus.u_kem.slots.retained.share0.mem[n],
                 dut.soc.u_bus.u_kem.slots.retained.share1.mem[n]} !== 64'b0)
                $fatal(1,"retained copy survived wipe");
    endtask
`endif
    // Exercise transport errors after a real command.
`ifdef QUARC_CRYPTO_SIGN
    integer signature_bytes = 0;
`ifdef QUARC_SIGN_AUTH
    integer response_fd, proof_bytes = 0, generations = 0;
    logic completed = 0, rejected = 0;
    initial if (!$test$plusargs("sign_fault") && !$test$plusargs("sign_alarm")) begin
        response_fd = $fopen("build/ulx3s-response.bin","wb");
        if (!response_fd) $fatal(1,"response file");
    end
    always @(posedge clk) begin
        if (dut.sign_fault && dut.grant) rejected <= 1;
        if (dut.proof_step) begin
            if (dut.count !== proof_bytes[12:0] || dut.proof_q !== dut.proof[proof_bytes])
                $fatal(1,"proof ROM transfer at %d",proof_bytes);
            proof_bytes <= proof_bytes + 1;
        end
        if (dut.soc.u_bus.signing_service.service.generate_start) begin
            if (proof_bytes != 5261 || generations != 0 || $test$plusargs("sign_fault"))
                $fatal(1,"unauthorized generation");
            generations <= generations + 1;
        end
        if (dut.sign_valid) begin
            if (generations != 1 || dut.soc.policy_state != 2 || !dut.soc.confirmed ||
                dut.state != dut.Drain || dut.sign_last !== (signature_bytes == 5260))
                $fatal(1,"invalid authenticated response");
            if (response_fd) $fwrite(response_fd,"%c",dut.response);
            signature_bytes <= signature_bytes + 1;
        end
        if (dut.sign_done) begin
            if (!dut.sign_wiped || signature_bytes != 5261 || dut.state != dut.Wipe)
                $fatal(1,"premature completion");
            $fclose(response_fd);
            completed <= 1;
        end
        if (dut.state == dut.Passed && !completed) $fatal(1,"missing completion");
    end
`else
    logic erased = 0;
    always @(posedge clk) begin
        if (dut.sign_valid) begin
            if (dut.soc.policy_state != 2 || !dut.soc.confirmed ||
                dut.state != dut.Drain || dut.sign_last !== (signature_bytes == 3308))
                $fatal(1,"invalid signing release");
            signature_bytes <= signature_bytes + 1;
        end
        if (dut.state == dut.Wipe) begin
            if (dut.sign_fault || dut.soc.sign_key_valid || dut.sign_valid || dut.sign_ready)
                $fatal(1,"explicit wipe failed to isolate signer");
            if (dut.sign_wiped) erased <= 1;
        end
        if (dut.state == dut.Passed && (!erased || signature_bytes != 3309))
            $fatal(1,"incomplete signature or wipe");
    end
`endif
`endif
    logic injected = 0;
    integer expected_reports = 0;
    initial begin
`ifdef QUARC_CRYPTO_SIGN
`ifdef QUARC_SIGN_AUTH
        if ($test$plusargs("sign_alarm")) begin
            // The public key has drained. Revoke before any signature transfer.
            wait (signature_bytes == 1952);
            @(negedge clk);
            while (!dut.sign_valid) @(negedge clk);
            if (!dut.soc.u_bus.signing_service.service.key_valid) $fatal(1,"no live key");
            force dut.soc.u_bus.signing_raw_fail = 1;
            #1;
            if (!dut.sign_fault || dut.sign_valid || dut.response !== 0 ||
                dut.soc.u_bus.signing_service.service.key_valid)
                $fatal(1,"alarm failed to isolate signer");
            expected_reports = 3;
            injected = 1;
        end else
`endif
        if ($test$plusargs("sign_fault")) begin
`ifdef QUARC_SIGN_AUTH
            wait (dut.state == dut.Request);
            @(negedge clk);
            dut.proof[5260] = dut.proof[5260] ^ 8'h01;
`else
            wait (dut.state == dut.Message && dut.msg_ready);
            @(negedge clk);
            force dut.soc.u_bus.signing_raw_fail = 1;
`endif
            expected_reports = 3;
            injected = 1;
        end else
`endif
        if ($test$plusargs("download_error")) begin
            // Interrupt public key readback after the first successful word.
            wait (dut.enable && !dut.write_bus && dut.addr == 20 && dut.index == 1);
            @(negedge clk);
            force dut.err = 1;
            injected = 1;
        end else if ($test$plusargs("upload_error")) begin
            // Reject a ciphertext word while the encapsulated session is live.
            wait (reports == 2 && dut.enable && dut.write_bus && dut.addr == 16 && dut.index == 1);
            @(negedge clk);
`ifdef QUARC_CRYPTO_RETAIN
            if (!rebooted || dut.soc.u_bus.session_valid)
                $fatal(1,"encapsulation session survived warm reset");
`else
            if (!dut.soc.u_bus.session_valid) $fatal(1,"no live session before upload error");
`endif
            expected_reports = 2;
            force dut.err = 1;
            injected = 1;
        end else if ($test$plusargs("bad_status")) begin
            wait (dut.irq && dut.enable && dut.addr == 4);
            @(negedge clk);
            force dut.result = 32'h0127_000a; // one public word short
            injected = 1;
`ifdef QUARC_CRYPTO_RETAIN
        end else if ($test$plusargs("restore_timeout")) begin
            wait (rebooted && dut.soc.u_bus.u_kem.recovering);
            repeat (40) @(negedge clk);
            if (!dut.soc.service_pending || !dut.soc.u_bus.u_kem.recovering)
                $fatal(1,"watchdog inactive during restore");
            // Withhold the engine cleanup acknowledgement. The real
            // watchdog must expire without a firmware request or host help.
            force dut.soc.u_bus.u_kem.clean = 0;
            wait (dut.timeout_fault);
            @(negedge clk);
            release dut.soc.u_bus.u_kem.clean;
            if (pending_cycles != (1<<21) || dut.soc.rst_n || dut.soc.u_bus.slot_valid)
                $fatal(1,"restore timeout isolation after %d clocks",pending_cycles);
            expected_reports = 2;
            injected = 1;
`endif
        end else if ($test$plusargs("timeout")) begin
            wait (dut.soc.service_pending && dut.soc.confirmed && dut.soc.u_bus.u_kem.start);
            @(negedge clk);
            force dut.timeout_fault = 1;
            injected = 1;
        end
    end
    initial if (!$test$plusargs("scrub_error")) begin
        wait (led == 3'b100 || led == 3'b010);
        if (injected != ($test$plusargs("sign_alarm") || $test$plusargs("sign_fault") || $test$plusargs("restore_timeout") || $test$plusargs("bad_status") || $test$plusargs("timeout") ||
                         $test$plusargs("download_error") || $test$plusargs("upload_error")))
            $fatal(1,"expected fault injection");
        if (led != (injected ? 3'b100 : 3'b010) || reports != (injected ? expected_reports : 3) || dut.grant)
            $fatal(1,"fixture failure after %0d reports, led=%b",reports,led);
        repeat (8) @(posedge clk);
        if (dut.soc.rst_n || dut.soc.u_bus.session_valid || dut.irq)
            $fatal(1,"grant still live");
`ifdef QUARC_CRYPTO_DRBG
        if (dut.soc.u_bus.private_random.instantiated ||
            dut.soc.u_bus.private_random.drbg.key !== 0 ||
            dut.soc.u_bus.private_random.drbg.result !== 0)
            $fatal(1,"generator state survived grant revocation");
        // 64 raw words per startup or lifecycle batch, 53+53+5 words to KEM.
        if (!injected && (raw_words != RawExpected || delivered != 111))
            $fatal(1,"unexpected generator counts: raw=%0d delivered=%0d",raw_words,delivered);
`endif
`ifdef QUARC_CRYPTO_RETAIN
        if (!injected && (!rebooted || recovered != 2))
            $fatal(1,"expected recovery at transition and reboot, got %d",recovered);
        repeat (4100) @(posedge clk);
        if (!dut.soc.u_bus.retention_done || dut.soc.u_bus.u_kem.slots.retained.occupied)
            $fatal(1,"incomplete ownership wipe");
        check_erased();
`endif
`ifdef QUARC_CRYPTO_SIGN
`ifdef QUARC_SIGN_AUTH
        if ($test$plusargs("sign_alarm")) begin
            if (!rejected || generations != 1 || signature_bytes != 1952)
                $fatal(1,"signature released after alarm");
            // The slot erases 4,032 bytes in parallel with the longer verifier scrub.
            repeat (4100) @(posedge clk);
        end
        if ($test$plusargs("sign_fault") &&
            (!rejected || proof_bytes != 5261 || generations != 0 || signature_bytes != 0))
            $fatal(1,"bad proof was not tested");
        if (generations == 1) for (int n=0;n<4032;n++)
            if (dut.soc.u_bus.signing_service.service.signer.slot.sk[n] !== 0)
                $fatal(1,"incomplete signature key wipe");
        if ($test$plusargs("sign_alarm")) begin
            // Allow the 5,200-cycle verifier scrub and control handoffs.
            repeat (1120) @(posedge clk);
            if (!dut.sign_wiped || dut.sign_valid || dut.sign_access)
                $fatal(1,"alarm cleanup failed");
        end
`else
        if (injected && signature_bytes != 0) $fatal(1,"release after fault");
`endif
        if (!injected) $display("PASS: verified signing and slot wipe");
`endif
        if (injected) $display("PASS: ULX3S Crypto failure LED and grant revocation");
        else $display("PASS: ULX3S Crypto APB loopback, session match and grant revocation in %0d clocks",
                      dut.elapsed);
        $finish;
    end
`ifdef QUARC_CRYPTO_SIGN
    initial begin
        repeat (1<<26) @(posedge clk);
        $fatal(1,"signing fixture timeout at %d",dut.state);
    end
`else
    initial #700_000_000 $fatal(1,"fixture timeout");
`endif
endmodule
`default_nettype wire
