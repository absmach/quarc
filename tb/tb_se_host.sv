// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_se_host;
    logic clk_25mhz=0, cs_n=1, sck=0, mosi=0;
    always #20 clk_25mhz=!clk_25mhz;
    wire clk, eligible, platform_fault, miso, miso_oe;
    wire cleanup_done, fatal, escalated;
    wire enrolled, connected, key_valid, fault, wiped, generate_ready, enroll_ready;
    wire raw_ready, sign_raw_ready, entropy_ready;
    logic [31:0] raw_word=1000, sign_raw_word=0, entropy_word=370;
    logic generate_i=0, enroll_i=1, negotiation_i=0, status_grant=1;
    logic [255:0] device_i=0, signer_i=0;
    logic [10:0] public_addr=0;
    wire [7:0] public_byte;
    quarc_se_host dut (
        .uart_rx(1'b1), .uart_tx(), .led(),
        .authorized(1'b1), .owner_i(32'd7), .generate_grant_i(1'b1),
        .raw_valid(1'b1), .sign_raw_valid(1'b1), .entropy_valid(1'b1),
        .raw_fail(1'b0), .sign_raw_fail(1'b0), .entropy_fail(1'b0), .*
    );
    wire expect_oe = enrolled && negotiation_i && (!connected || status_grant);
    always @(posedge clk) begin
        if (raw_ready) raw_word <= raw_word+1;
        if (sign_raw_ready) sign_raw_word <= sign_raw_word+1;
        if (entropy_ready) entropy_word <= entropy_word+1;
        if ((!expect_oe && (miso || miso_oe)) || (!enrolled && connected)) $fatal(1,"host isolation");
        if (dut.soc.u_bus.kem_sel || dut.soc.u_bus.service_sel) $fatal(1,"CPU aperture");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    function automatic [7:0] host_byte();
        if ($fscanf(32'h80000000,"%h",host_byte)!=1) $fatal(1,"host input");
    endfunction
    `include "tb/se_spi_transfer.svh"
    initial begin : scenario
        integer n;
        tick();
        if (!$test$plusargs("mfg"))
            dut.soc.bank0 = {~34'h2_0000_0001,34'h2_0000_0001};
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
        if (!enroll_ready) $fatal(1,"enrollment unavailable");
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
        if (!fatal || escalated || !cleanup_done || !platform_fault || !wiped || key_valid || enrolled || connected ||
            dut.device_id!==0 || dut.pinned_signer!==0 || dut.endpoint.packet!==0 ||
            dut.channel.core.packets.slot.tx_key!==0 || dut.channel.core.packets.slot.rx_key!==0)
            $fatal(1,"revoked state");
        $display("PASS channel complete");
        $finish;
    end
    initial begin
        repeat (80000000) tick();
        $fatal(1,"SE host deadline");
    end
endmodule
`default_nettype wire
