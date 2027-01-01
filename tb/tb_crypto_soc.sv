// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns/1ps
module tb_crypto_soc;
    `include "formal/pmp_policy.svh"
    logic clk=0, access_ok=0, abort_req=0, transition=0;
    logic [7:0] mask=8'h03;
    logic sel=0, en=0, wr=0;
    logic [7:0] addr=0;
    logic [31:0] wd=0;
    wire ready, err, irq, timeout_fault;
    wire [31:0] rd;
    always #20 clk=!clk;
    logic [1:0] target=1;
`ifdef QUARC_CRYPTO_SIGN
    logic rma_poll_q=0;
`ifdef QUARC_SIGN_AUTH
    logic sign_sealed=0, sign_revoke=0, sign_access=0, sign_request=0, sign_accept=0;
    logic [31:0] sign_owner=7;
    logic [255:0] sign_anchor;
    logic [191:0] sign_nonce;
    logic [127:0] sign_payload;
    logic [7:0] sign_proof;
    logic sign_proof_valid=0, sign_proof_last=0;
    wire [255:0] sign_challenge;
    wire sign_ready, sign_proof_ready, sign_done, sign_fault, sign_wiped;
    wire sign_valid, sign_last;
    wire [7:0] sign_byte;
`else
    logic sign_access=1, sign_generate_grant=1, sign_grant=1, sign_wipe=0;
    logic [31:0] sign_owner=7, sign_length=16;
    logic sign_generate=0, sign_request=0, sign_accept=0;
    logic [10:0] sign_pk_addr=0;
    logic [7:0] sign_message=0;
    logic sign_message_valid=0, sign_message_last=0;
    wire sign_generate_ready, sign_ready, sign_key_valid, sign_fault, sign_timeout;
    wire sign_wiped, sign_message_ready, sign_valid, sign_last;
    wire [7:0] sign_pk_byte, sign_byte;
`endif
`endif
    quarc_top dut (
`ifdef QUARC_CRYPTO_SIGN
`ifdef QUARC_SIGN_AUTH
        .lc_done(), .lc_error(),
        .sign_sealed, .sign_revoke, .sign_access, .sign_owner, .sign_anchor, .sign_nonce,
        .sign_challenge, .sign_request, .sign_payload, .sign_proof, .sign_proof_valid,
        .sign_proof_last, .sign_ready, .sign_proof_ready, .sign_done, .sign_fault, .sign_wiped,
`else
        .sign_access, .sign_generate_grant, .sign_grant, .sign_wipe, .sign_owner,
        .sign_generate, .sign_request, .sign_generate_ready, .sign_ready,
        .sign_key_valid, .sign_fault, .sign_timeout, .sign_wiped,
        .sign_pk_addr, .sign_pk_byte, .sign_length, .sign_message,
        .sign_message_valid, .sign_message_last, .sign_message_ready,
`endif
        .sign_byte, .sign_valid, .sign_last, .sign_accept,
`endif
        .clk_25mhz(clk), .uart_rx(1'b1), .uart_tx(), .spi_sck(1'b0),
        .spi_mosi(1'b0), .spi_miso(), .spi_cs_n(1'b1), .led(),
        .access_i(access_ok), .abort_i(abort_req), .slot_mask(mask),
        .timeout_o(timeout_fault),
        .lc_transition(transition), .lc_authorized(1'b1), .lc_root_valid(1'b1),
        .lc_target(target), .psel(sel), .penable(en), .pwrite(wr), .paddr(addr),
        .pprot(3'b001), .pstrb(wr ? 4'hf : 4'h0), .pwdata(wd),
        .pready(ready), .pslverr(err), .irq(irq), .prdata(rd)
    );
    wire [255:0] secret = dut.u_bus.session0 ^ dut.u_bus.session1;
    logic [255:0] first;
    // Match scripts/gen_mlkem_kat.py private_vectors(). Override only
    // testbench entropy data, preserving the real valid/ready and health path.
    bit kat_mode;
    logic [31:0] expected[0:871];
    logic [31:0] entropy_word=370;
    always @(posedge clk)
        if (kat_mode && dut.u_bus.kem_ready && dut.u_bus.kem_valid)
            entropy_word <= entropy_word + 1;
    always @(negedge clk)
        if (kat_mode) force dut.u_bus.kem_word = entropy_word;

    task automatic check_session(input integer base);
        if (!dut.u_bus.session_valid) $fatal(1,"missing private session");
        for (int j=0;j<8;j++)
            if (secret[j*32+:32] !== expected[base+j])
                $fatal(1,"private session mismatch at vector offset %0d",base);
    endtask

    integer starts=0, pending_cycles=0;
    logic stall_test=0;
    always @(posedge clk) begin
        if (dut.service_pending) pending_cycles <= pending_cycles + 1;
        else pending_cycles <= 0;
        if (timeout_fault && !stall_test) $fatal(1,"unexpected watchdog expiry");
    end
    always @(posedge clk) begin
        // Check the processor's live outputs at the confirmation request,
        // before policy storage has acknowledged the new version.
        if (dut.boot_confirm || dut.confirmed) begin
            if (dut.u_ibex.u_ibex_core.csr_pmp_cfg !== Config ||
                dut.u_ibex.u_ibex_core.csr_pmp_addr !== Regions ||
                dut.u_ibex.u_ibex_core.csr_pmp_mseccfg !== 3'b011)
                $fatal(1,"boot confirmation without the locked PMP map");
        end
        if (dut.u_bus.u_kem.start) starts <= starts + 1;
        if (irq && (!dut.confirmed || !dut.u_bus.kem_idle)) $fatal(1,"early report");
        if (dut.rst_n && dut.data_rvalid && dut.data_err) begin
`ifdef QUARC_CRYPTO_SIGN
            // RMA revokes the ROM's polling read and sends Ibex to halt.
            if (!rma_poll_q || !dut.u_bus.unmapped_q || dut.data_rdata!==0)
`endif
            // An entropy alarm closes the mailbox and stops the service.
            if (!dut.u_bus.kem_fail || !dut.u_bus.service_err)
                $fatal(1,"private bus error");
        end
        if (dut.boot_failed) $fatal(1,"boot failure");
    end

    task automatic apb(input logic write_req, input logic [7:0] offset,
                       input logic [31:0] value, input logic reject=0);
        sel=1; wr=write_req; addr=offset; wd=write_req ? value : 0;
        @(negedge clk); en=1; #1;
        if (ready !== 1 || err !== reject || rd !== ((write_req || reject) ? 0 : value))
            $fatal(1,"APB offset=%h value=%h data=%h error=%b",offset,value,rd,err);
        @(negedge clk); sel=0; en=0;
    endtask
    task automatic arm;
        wait(dut.confirmed && !dut.u_bus.service.wipe);
        @(negedge clk);
        apb(0,4,1);
        apb(1,8,1);
    endtask
    task automatic check_report(input logic [31:0] status);
        wait(irq);
        @(negedge clk);
        apb(0,4,status);
        if (!status[3]) apb(0,20,0,1);
    endtask
`ifdef QUARC_CRYPTO_SIGN
`ifdef QUARC_SIGN_AUTH
    `include "tb/crypto_auth_soc.svh"
`else
    `include "tb/crypto_sign_soc.svh"
`endif
`endif
`ifdef QUARC_REGISTER_FETCH
    `include "tb/crypto_fetch.svh"
`endif
    logic [31:0] words[0:295];
    initial begin
        kat_mode=$test$plusargs("kat");
        if (kat_mode) $readmemh("kat/kem_private.mem",expected);
        repeat (5) @(negedge clk);
        access_ok=1;
`ifdef QUARC_REGISTER_FETCH
        cancel_fetches();
`endif
        arm();
`ifdef QUARC_REGISTER_FETCH
        if (consecutive_fetches == 0) $fatal(1,"no consecutive fetches");
        $display("PASS registered fetch cancellation, reboot and back-to-back reads");
`endif
        apb(1,0,'h22); // Unallocated by the platform, empty in hardware.
        check_report(6);
        if (starts != 0) $fatal(1,"unauthorized slot");
        apb(1,12,1);
        apb(1,0,'h12);
        check_report((296<<16)|10);
        for (int i=0;i<296;i++) begin
            words[i]=kat_mode ? expected[i] : dut.u_bus.u_kem.engine.pk[i];
            apb(0,20,words[i]);
        end
        apb(1,12,1);
        apb(1,0,'h12); // Write-once slot.
        check_report(6);
        apb(1,12,1);
        for (int i=0;i<296;i++) apb(1,16,words[i]);
        apb(1,0,5); // Manufacturing denies encapsulation.
        check_report(6);
        if (starts != 1) $fatal(1,"policy denial started engine");
        apb(1,12,1);
        transition=1;
        @(negedge clk); transition=0;
        wait(dut.u_bus.lc_done);
        arm();
`ifdef QUARC_CRYPTO_SIGN
        exercise_signer();
        $finish;
`endif
        if (kat_mode) begin
            // The reference stream includes three decapsulations before
            // encapsulation. All three must give the same public report.
            for (int run=0;run<3;run++) begin
                for (int i=0;i<272;i++) begin
                    logic [31:0] ct;
                    ct=expected[296+i];
                    if (run==1 && i==0) ct[0]=!ct[0];
                    if (run==2 && i==271) ct[24]=!ct[24];
                    apb(1,16,ct);
                end
                apb(1,0,'h11);
                check_report(2);
                check_session(568+run*8);
                apb(1,12,1);
            end
        end
        for (int i=0;i<296;i++) apb(1,16,words[i]);
        apb(1,0,5);
        check_report((272<<16)|10);
        if (kat_mode) check_session(864);
        first=secret;
        if (!dut.u_bus.session_valid || first == 0 || $isunknown(first))
            $fatal(1,"missing private session");
        for (int i=0;i<272;i++) begin
            words[i]=kat_mode ? expected[592+i] : dut.u_bus.u_kem.engine.ct[i];
            apb(0,20,words[i]);
        end
        apb(1,12,1);
        for (int i=0;i<272;i++) apb(1,16,words[i]);
        apb(1,0,'h11);
        check_report(2);
        if (starts != (kat_mode ? 6 : 3) || !dut.u_bus.session_valid || secret !== first)
            $fatal(1,"private session mismatch");
        apb(1,12,1);
`ifdef QUARC_CRYPTO_DRBG
        force dut.u_bus.private_entropy.noise = 0;
        wait(dut.u_bus.kem_fail);
        @(negedge clk);
        if (dut.u_bus.session_valid || dut.u_bus.session0 !== 0 ||
            dut.u_bus.session1 !== 0 || dut.u_bus.kem_valid || irq)
            $fatal(1,"entropy alarm did not isolate live session");
        @(negedge clk);
        if (dut.u_bus.u_kem.engine.session0 !== 0 || dut.u_bus.u_kem.engine.session1 !== 0 ||
            dut.u_bus.private_random.drbg.key !== 0 || dut.u_bus.private_random.drbg.result !== 0)
            $fatal(1,"entropy alarm did not clear private state");
        release dut.u_bus.private_entropy.noise;
        apb(1,0,'h11,1);
        // The stop must outlast the watchdog. Shorten one period to see it.
        repeat (200) @(negedge clk);
        if (!dut.u_bus.u_timer.wdt_enable) $fatal(1,"watchdog not enabled");
        force dut.u_bus.u_timer.wdt_count = 40;
        @(negedge clk);
        release dut.u_bus.u_timer.wdt_count;
        repeat (5000) begin
            @(negedge clk);
            if (!dut.rst_n || dut.wdt_hold != 0) $fatal(1,"watchdog cleared an alarm");
        end
        if (!dut.u_bus.kem_fail || starts != 3) $fatal(1,"alarm lost before reset");
        $display("PASS: private HMAC_DRBG path and live session revocation on entropy alarm");
`else
        for (int i=0;i<272;i++) apb(1,16,words[i]);
        apb(1,0,'h11);
        wait(dut.u_bus.u_kem.start);
        @(negedge clk);
        if (kat_mode) begin
            // Hold the final decapsulation at its first entropy handshake.
            stall_test=1;
            force dut.u_bus.kem_valid=0;
            wait(timeout_fault);
            @(negedge clk);
            if (pending_cycles != (1<<21) || dut.rst_n || irq || dut.u_bus.session_valid)
                $fatal(1,"watchdog deadline or isolation");
            release dut.u_bus.kem_valid;
            apb(0,4,0,1);
            // The scrub and measured boot must run without a supervisor.
            wait(dut.confirmed && dut.u_bus.kem_idle);
            @(negedge clk);
            if (!timeout_fault || dut.u_bus.slot_valid || dut.u_bus.session_valid)
                $fatal(1,"watchdog recovery");
            apb(1,0,'h12,1);
            apb(0,20,0,1);
        end
`endif
        abort_req=1; #1;
        if (irq || dut.u_bus.session_valid || rd != 0 || dut.rst_n)
            $fatal(1,"revocation");
        @(negedge clk); abort_req=0;
        if (timeout_fault) $fatal(1,"watchdog grant reset");
        stall_test=0;
        arm();
        if (dut.u_bus.slot_valid || dut.u_bus.session_valid || irq || dut.policy_state != 1)
            $fatal(1,"state after abort");
        if (kat_mode) $display("PASS: APB ML-KEM known answers, implicit rejection and watchdog recovery");
        $display("PASS: Crypto APB, Ibex, slot and lifecycle denials, ML-KEM round trip and abort");
        $finish;
    end
`ifdef QUARC_CRYPTO_SIGN
    initial begin
        repeat (40000000) @(posedge clk);
        $fatal(1,"signing timeout lifecycle=%d",dut.policy_state);
    end
`else
    initial #400_000_000 $fatal(1,"TIMEOUT pc=%h confirmed=%b",dut.instr_addr,dut.confirmed);
`endif
endmodule
`default_nettype wire
