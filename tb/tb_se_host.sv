// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_se_host;
    `include "formal/pmp_policy.svh"
    logic authorized=1;
    logic clk_25mhz=0, cs_n=1, sck=0, mosi=0;
    always #20 clk_25mhz=!clk_25mhz;
    wire clk, eligible, platform_fault, miso, miso_oe;
    wire cleanup_done, fatal, escalated;
    wire enrolled, connected, key_valid, fault, wiped, generate_ready, enroll_ready;
    wire raw_ready, sign_raw_ready, entropy_ready;
    logic [31:0] raw_word=1000, sign_raw_word=0, entropy_word=370;
    logic raw_fail=0, sign_raw_fail=0, entropy_fail=0;
    logic generate_i=0, enroll_i=1, negotiation_i=0, status_grant=1;
    logic [255:0] device_i=0, signer_i=0;
    logic record_valid_i=0;
    logic [31:0] record_owner_i=7;
    logic [255:0] record_device_i=0, record_signer_i=0;
    logic [10:0] public_addr=0;
    wire [7:0] public_byte;
    // Model a protected backend with an acknowledgement held until
    // request release. Durable ownership survives ordinary isolation.
    wire storage_req, storage_retire;
    logic storage_ack=0, storage_fault=0, retained=1;
    logic [14:0] delay_q=0;
    always @(posedge clk) begin
        if (!storage_req) begin
            storage_ack <= 0;
            delay_q <= 0;
        end else if (!storage_ack) begin
            if (storage_retire && (!$test$plusargs("rma") || !dut.retire_allowed))
                $fatal(1,"unauthorized retirement");
            if (delay_q == 17000) begin
                if (storage_retire) retained <= 0;
                storage_ack <= 1;
            end else delay_q <= delay_q+1;
        end
        if (cleanup_done && (storage_req || storage_ack || retained == $test$plusargs("rma")))
            $fatal(1,"storage cleanup scope");
    end
    quarc_se_host #(.HasStorage(1)) dut (
        .uart_rx(1'b1), .uart_tx(), .led(),
        .authorized, .owner_i(32'd7), .generate_grant_i(1'b1),
        .raw_valid(1'b1), .sign_raw_valid(1'b1), .entropy_valid(1'b1),
        .raw_fail, .sign_raw_fail, .entropy_fail, .*
    );
    wire expect_oe = enrolled && negotiation_i && (!connected || status_grant);
    always @(posedge clk) begin
        if (raw_ready) raw_word <= raw_word+1;
        if (sign_raw_ready) sign_raw_word <= sign_raw_word+1;
        if (entropy_ready) entropy_word <= entropy_word+1;
        if ((!expect_oe && (miso || miso_oe)) || (!enrolled && connected)) $fatal(1,"host isolation");
        if (dut.soc.u_bus.kem_sel || dut.soc.u_bus.service_sel) $fatal(1,"CPU aperture");
    end
    integer measurements=0;
    always @(posedge clk) begin
        if (dut.soc.verdict) measurements <= measurements+1;
        if (eligible && (dut.soc.u_ibex.u_ibex_core.csr_pmp_cfg !== Config ||
                         dut.soc.u_ibex.u_ibex_core.csr_pmp_addr !== Regions ||
                         dut.soc.u_ibex.u_ibex_core.csr_pmp_mseccfg !== 3'b011))
            $fatal(1,"PMP policy");
        if (dut.se_hold && (dut.soc.rst_n || eligible || dut.grant || miso_oe))
            $fatal(1,"processor hold");
    end
    task automatic dirty_peripherals;
        for (int i=0;i<32;i++) begin
            dut.soc.u_bus.u_sha3.u_core.u_share0.mem[i]='1;
            dut.soc.u_bus.u_sha3.u_core.u_share1.mem[i]='1;
        end
        for (int i=0;i<256;i++) begin
            dut.soc.u_bus.u_ntt.u_core.gen_bank[0].u_ram.mem[i]='1;
            dut.soc.u_bus.u_ntt.u_core.gen_bank[1].u_ram.mem[i]='1;
        end
    endtask
    task automatic check_clean;
        for (int i=0;i<32;i++)
            if (dut.soc.u_bus.u_sha3.u_core.u_share0.mem[i] !== 0 ||
                dut.soc.u_bus.u_sha3.u_core.u_share1.mem[i] !== 0) $fatal(1,"SHA residue %d",i);
        for (int i=0;i<256;i++)
            if (dut.soc.u_bus.u_ntt.u_core.gen_bank[0].u_ram.mem[i] !== 0 ||
                dut.soc.u_bus.u_ntt.u_core.gen_bank[1].u_ram.mem[i] !== 0) $fatal(1,"NTT residue %d",i);
        if (!cleanup_done || !dut.se_hold || !dut.se_ram_clean || dut.se_ram_fault ||
            dut.soc.u_ibex.gen_regfile_ff.register_file_i.rf_reg !== {32{39'h2a_0000_0000}}) // ECC of zero
            $fatal(1,"CPU cleanup");
        // Reset must also clear words held in the processor pipeline.
        if ({dut.soc.u_ibex.u_ibex_core.if_stage_i.instr_rdata_id_o,
             dut.soc.u_ibex.u_ibex_core.if_stage_i.instr_rdata_alu_id_o,
             dut.soc.u_ibex.u_ibex_core.if_stage_i.gen_prefetch_buffer.prefetch_buffer_i.fifo_i.rdata_q,
             dut.soc.u_ibex.u_ibex_core.wb_stage_i.g_writeback_stage.rf_wdata_wb_q} !== 0)
            $fatal(1,"CPU pipeline residue");
        for (int i=0;i<8192;i++)
            if (dut.soc.u_bus.u_data_ram.ram.mem[i] !== 0) $fatal(1,"RAM residue %d",i);
    endtask
    task automatic tick;
        @(negedge clk);
    endtask
    function automatic [7:0] host_byte();
        logic [7:0] value;
        if ($fscanf(32'h80000000,"%h",value)!=1) $fatal(1,"host input");
        host_byte=value;
    endfunction
    `include "tb/se_spi_transfer.svh"
    initial begin : scenario
        integer n;
        logic [137:0] saved_policy;
        tick();
        for (int i=0;i<8192;i++) dut.soc.u_bus.u_data_ram.ram.mem[i]=~i;
        dirty_peripherals();
        if ($test$plusargs("rma"))
            dut.soc.bank0 = {~34'h3_0000_0001,34'h3_0000_0001};
        else if (!$test$plusargs("mfg"))
            dut.soc.bank0 = {~34'h2_0000_0001,34'h2_0000_0001};
        if ($test$plusargs("sha-fault") || $test$plusargs("ntt-fault")) begin
            if ($test$plusargs("sha-fault")) begin
                wait(dut.soc.u_bus.sha_we);
                wait(!dut.soc.u_bus.sha_we);
                tick();
                dut.soc.u_bus.u_sha3.u_core.u_share0.mem[31]='1;
                dut.soc.u_bus.u_sha3.u_core.u_share1.mem[31]='1;
            end else begin
                wait(dut.soc.u_bus.ntt_done);
                tick();
                dut.soc.u_bus.u_ntt.u_core.gen_bank[0].u_ram.mem[255]='1;
            end
            repeat (17000) tick();
            if (!fatal || !dut.se_ram_fault || !dut.se_hold || cleanup_done || measurements!=0)
                $fatal(1,"peripheral fault handling");
            $display("PASS peripheral readback failure blocks boot and cleanup acknowledgement");
            $finish;
        end
        if ($test$plusargs("storage-fault")) begin
            wait(storage_req); tick();
            storage_fault=1; tick(); storage_fault=0;
            repeat (18000) tick();
            if (!fatal || !dut.se_hold || storage_req || cleanup_done || measurements!=0)
                $fatal(1,"storage failure reopened");
            $display("PASS storage failure blocks boot and cleanup acknowledgement");
            $finish; tick();
        end
        wait(dut.se_ram_clean); tick();
        if (!storage_req || cleanup_done || !dut.se_hold) $fatal(1,"early storage release");
        wait(cleanup_done); check_clean();
        if ($test$plusargs("rma")) begin
            if (!dut.soc.se_wipe) $fatal(1,"missing RMA wipe");
            repeat (8) tick();
            if (dut.soc.se_wipe || !dut.soc.u_bus.u_lifecycle.wiped ||
                !dut.se_hold || eligible || fatal || measurements!=0)
                $fatal(1,"RMA acknowledgement or release");
            check_clean();
            $display("PASS RMA acknowledges verified cleanup and keeps Ibex reset");
            $finish; tick();
        end
        wait(dut.soc.confirmed);
        repeat (8) tick();
        if ($test$plusargs("mfg")) begin
            cs_n=0;
            repeat (16) tick();
            if (eligible || generate_ready || enroll_ready || enrolled || miso_oe)
                $fatal(1,"manufacturing access");
            $display("PASS SE host isolated in Manufacturing");
            $finish; tick();
        end
        if (!eligible || platform_fault || fatal) $fatal(1,"boot");
        while (!generate_ready) begin
            if (fatal || escalated) $fatal(1,"startup cleanup");
            tick();
        end
        saved_policy={dut.soc.bank0,dut.soc.bank1,dut.soc.selector};
        if ($value$plusargs("entropy-fault=%d",n)) begin
            // Any one noise source reports for a single cycle.
            authorized=1;
            while (!dut.grant) tick();
            {entropy_fail,sign_raw_fail,raw_fail} = 3'b001 << n;
            #1;
            if (!fatal || dut.grant) $fatal(1,"entropy source %0d ignored",n);
            tick();
            {entropy_fail,sign_raw_fail,raw_fail} = 0;
            repeat (40000) tick();
            authorized=0; repeat (4) tick(); authorized=1; repeat (40) tick();
            if (!fatal || dut.grant || !cleanup_done || enrolled || key_valid)
                $fatal(1,"entropy source %0d reopened",n);
            $display("PASS entropy source %0d failure closes the SE until cold reset",n);
            $finish; tick();
        end
        if ($value$plusargs("cpu-fault=%d",n)) begin
            // One flipped bit inside or at the processor must close the SE.
            authorized=0; wait(cleanup_done); repeat (2) tick(); authorized=1;
            wait(dut.soc.rst_n);
            if (n==1) wait(dut.soc.data_rvalid); else wait(dut.soc.instr_rvalid);
            #1;
            case (n)
                0: force dut.soc.instr_intg = dut.soc.instr_intg ^ 7'h01;
                1: force dut.soc.data_intg = dut.soc.data_intg ^ 7'h10;
                2: force dut.soc.u_ibex.u_ibex_core.if_stage_i.pc_id_o =
                       dut.soc.u_ibex.u_ibex_core.if_stage_i.pc_id_o ^ 32'h10;
                default: $fatal(1,"fault number");
            endcase
            @(posedge clk); #1;
            case (n)
                0: release dut.soc.instr_intg;
                1: release dut.soc.data_intg;
                default: release dut.soc.u_ibex.u_ibex_core.if_stage_i.pc_id_o;
            endcase
            repeat (40000) begin
                tick();
                if (fatal) break;
            end
            if (!fatal || eligible || enrolled) $fatal(1,"processor fault %0d ignored",n);
            repeat (40000) tick();
            if (!fatal || eligible || dut.soc.confirmed || !dut.se_hold) $fatal(1,"processor fault %0d reopened",n);
            $display("PASS processor fault %0d closes the SE until cold reset",n);
            $finish; tick();
        end
        if ($test$plusargs("restart")) begin
            if (measurements!=1 || !dut.grant) $fatal(1,"first boot");
            authorized=0;
            tick();
            if (!dut.se_hold || dut.grant) $fatal(1,"late hold");
            for (int i=0;i<8192;i++) dut.soc.u_bus.u_data_ram.ram.mem[i]=i+1;
            dirty_peripherals();
            wait(cleanup_done); check_clean();
            // The controller samples the low grant in the completed state.
            repeat (2) tick();
            if (dut.se_hold || dut.soc.rst_n || eligible) $fatal(1,"boot release");
            authorized=1;
            wait(dut.grant);
            if (!eligible || measurements!=2 || fatal || !dut.soc.confirmed ||
                {dut.soc.bank0,dut.soc.bank1,dut.soc.selector}!==saved_policy)
                $fatal(1,"restart or policy");
            $display("PASS RAM sweep, Ibex reset, preserved policy, fresh measurement and locked PMP");
            $finish; tick();
        end
        generate_i=1; tick(); generate_i=0;
        while (!key_valid) tick();
        if (enrolled || enroll_ready || fault) $fatal(1,"stale enrollment request");
        enroll_i=0;
        $write("identity ");
        for (int j=0;j<1952;j++) begin
            public_addr=j[10:0]; tick();
            $write("%02x",public_byte);
        end
        $display(""); $fflush();
        for (int j=0;j<32;j++) device_i[255-8*j-:8]=host_byte();
        for (int j=0;j<32;j++) signer_i[255-8*j-:8]=host_byte();
        if (dut.public_id !== device_i || enroll_ready) $fatal(1,"generated identity");
        record_device_i=device_i; record_signer_i=signer_i;
        record_valid_i=1; record_owner_i=8; tick();
        if (enroll_ready) $fatal(1,"wrong owner");
        record_owner_i=7; record_device_i[0]=!record_device_i[0]; tick();
        if (enroll_ready) $fatal(1,"wrong stored device");
        record_device_i=device_i; tick();
        if (!enroll_ready) $fatal(1,"enrollment unavailable");
        device_i[255]=!device_i[255]; enroll_i=1; tick();
        if (enrolled || enroll_ready) $fatal(1,"wrong device accepted");
        device_i=record_device_i; enroll_i=0; tick();
        signer_i[0]=!signer_i[0]; enroll_i=1; tick();
        if (enrolled || enroll_ready) $fatal(1,"wrong peer accepted");
        signer_i=record_signer_i; tick();
        if (enrolled) $fatal(1,"held enrollment");
        enroll_i=0; tick();
        enroll_i=1; tick(); enroll_i=0;
        device_i=0; signer_i=0;
        repeat (8) tick();
        if (!enrolled || enroll_ready || connected) $fatal(1,"binding");
        while ($fscanf(32'h80000000,"%d",n)==1) begin
            if (n==0) break;
            if (n>0) transfer(n);
            else begin
                case (n)
                    -1: status_grant=0;
                    -2: force dut.soc.se_cpu_alert=3'b010;
                    -3: begin negotiation_i=1; status_grant=1; end
                    default: $fatal(1,"event");
                endcase
                #1;
                if (n==-2 && (eligible || enrolled || connected || !platform_fault))
                    $fatal(1,"alert revocation");
                repeat (12) tick();
                if (n==-2) release dut.soc.se_cpu_alert;
                $display("event"); $fflush();
            end
        end
        repeat (100000) begin
            if (cleanup_done) break;
            tick();
        end
        check_clean();
        if ({dut.soc.bank0,dut.soc.bank1,dut.soc.selector}!==saved_policy)
            $fatal(1,"policy changed on alert");
        if (!fatal || escalated || !cleanup_done || !platform_fault || !wiped || key_valid || enrolled || connected ||
            dut.public_id!==0 || dut.device_id!==0 || dut.pinned_signer!==0 || dut.endpoint.packet!==0 ||
            dut.channel.core.packets.slot.tx_key!==0 || dut.channel.core.packets.slot.rx_key!==0)
            $fatal(1,"revoked state");
        $display("PASS channel complete");
        $finish;
    end
    initial begin
        repeat (2000000) tick();
        if (!eligible && !connected)
            $fatal(1,"boot deadline, measurements %d, alert %d, guard %d, fatal %b",
                   measurements,dut.alerts.state,dut.soc.u_guard.phase,fatal);
        repeat (78000000) tick();
        $fatal(1,"SE host deadline");
    end
endmodule
`default_nettype wire
