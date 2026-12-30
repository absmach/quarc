// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_se_crypto;
    `include "formal/pmp_policy.svh"
    logic clk=0, grant=0, sel=0, en=0, wr=0;
    logic [7:0] addr=0, mask=3;
    logic [31:0] wd=0, expected[0:871];
    wire [31:0] rd;
    wire ready, err, irq, timeout_fault, eligible, fault, miso;
    integer starts=0;
    always #20 clk=!clk;
    quarc_top dut (
        .clk_25mhz(clk), .uart_rx(1'b1), .uart_tx(), .led(),
        .spi_sck(1'b0), .spi_mosi(1'b0), .spi_miso(miso), .spi_cs_n(1'b1),
        .se_eligible_o(eligible), .se_fault_o(fault),
        .access_i(grant), .abort_i(1'b0), .slot_mask(mask), .timeout_o(timeout_fault),
        .psel(sel), .penable(en), .pwrite(wr), .paddr(addr), .pprot(3'b001),
        .pstrb(wr ? 4'hf : 4'h0), .pwdata(wd),
        .pready(ready), .pslverr(err), .irq(irq), .prdata(rd)
    );
    // Same stream offset as the encapsulation in private_vectors().
    // Keep the real entropy handshakes and health checks.
    logic [31:0] entropy=370+68;
    always @(negedge clk) force dut.u_bus.kem_word = entropy;
    always @(posedge clk) begin
        if (dut.u_bus.kem_ready && dut.u_bus.kem_valid) entropy <= entropy + 1;
        if (dut.u_bus.u_crypto.kem.start) starts <= starts + 1;
        if (miso || timeout_fault || dut.u_bus.kem_sel || dut.u_bus.service_sel)
            $fatal(1,"unexpected host, watchdog or CPU path");
        if (eligible && (dut.u_ibex.u_ibex_core.csr_pmp_cfg !== Config ||
                         dut.u_ibex.u_ibex_core.csr_pmp_addr !== Regions ||
                         dut.u_ibex.u_ibex_core.csr_pmp_mseccfg !== 3'b011))
            $fatal(1,"PMP not locked");
        if ((!eligible || !grant) && (irq || rd!==0 || dut.u_bus.session_valid ||
                         dut.u_bus.session0!==0 || dut.u_bus.session1!==0))
            $fatal(1,"output without authority");
    end
    task automatic apb(input logic write_req, input logic [7:0] offset,
                       input logic [31:0] value, input logic reject=0);
        sel=1; wr=write_req; addr=offset; wd=write_req ? value : 0;
        @(negedge clk); en=1; #1;
        if (ready !== 1 || err !== reject || rd !== ((write_req || reject) ? 0 : value))
            $fatal(1,"APB offset=%h value=%h data=%h error=%b",offset,value,rd,err);
        @(negedge clk); sel=0; en=0;
    endtask
    // Inject after PMP to exercise the bus decoder independently of Ibex.
    task automatic denied_cpu(input logic [31:0] address, input logic write_req);
        if (dut.cpu_req || dut.capture || dut.data_req) $fatal(1,"CPU bus occupied");
        force dut.data_req = 1'b1;
        force dut.data_addr = address;
        force dut.data_we = write_req;
        force dut.data_be = 4'hf;
        force dut.data_wdata = 32'h5;
        #1;
        if (!dut.data_gnt) $fatal(1,"missing CPU grant");
        @(negedge clk);
        release dut.data_req;
        release dut.data_addr;
        release dut.data_we;
        release dut.data_be;
        release dut.data_wdata;
        if (!dut.data_rvalid || !dut.data_err || dut.data_rdata!==0)
            $fatal(1,"CPU access to private aperture %h",address);
        @(negedge clk);
    endtask
    task automatic arm;
        wait(eligible && dut.u_bus.u_crypto.live && !dut.u_bus.u_crypto.wipe);
        @(negedge clk);
        apb(0,4,1);
        apb(1,8,1);
    endtask
    task automatic encapsulate;
        for (int i=0;i<296;i++) apb(1,16,expected[i]);
        apb(1,0,5);
    endtask
    wire [255:0] secret = dut.u_bus.session0 ^ dut.u_bus.session1;
    initial begin
        $readmemh("kat/kem_private.mem",expected);
        @(negedge clk);
        dut.bank0 = {~34'h2_0000_0001,34'h2_0000_0001};
        grant=1;
        wait(ready);
        @(negedge clk);
        if (eligible) $fatal(1,"early eligibility");
        apb(0,4,0,1);
        grant=0;
        wait(eligible);
        @(negedge clk);
        apb(0,4,0,1);
        grant=1;
        arm();
        apb(1,0,'h12); // Locked rejects key generation.
        wait(irq); @(negedge clk);
        apb(0,4,6); apb(1,12,1);
        if (starts!=0) $fatal(1,"unauthorized operation");
        encapsulate();
        wait(irq); @(negedge clk);
        apb(0,4,(272<<16)|10);
        if (!dut.u_bus.session_valid || starts!=1) $fatal(1,"missing private result");
        for (int i=0;i<8;i++)
            if (secret[i*32+:32] !== expected[864+i]) $fatal(1,"session mismatch");
        for (int i=0;i<272;i++) apb(0,20,expected[592+i]);
        denied_cpu(32'h1000_0400,1);
        denied_cpu(32'h1000_0404,0);
        denied_cpu(32'h1000_0900,0);
        denied_cpu(32'h1000_0908,1);
        force dut.lc_transition = 1'b1;
        #1;
        if (eligible || irq || dut.u_bus.session_valid || secret!==0)
            $fatal(1,"transition did not revoke result");
        @(negedge clk);
        release dut.lc_transition;
        arm();
        encapsulate();
        wait(dut.u_bus.u_crypto.kem.start);
        repeat (12) @(negedge clk);
        force dut.se_cpu_alert = 3'b010;
        #1;
        if (!fault || eligible || dut.u_bus.u_crypto.live) $fatal(1,"alert did not revoke");
        @(negedge clk);
        release dut.se_cpu_alert;
        repeat (6000) @(negedge clk);
        if (!fault || eligible || !dut.u_bus.kem_idle || starts!=2)
            $fatal(1,"fault did not latch or engine failed to scrub");
        apb(0,4,0,1);
        $display("PASS SE boot, locked PMP, grant, hardware encapsulation, transition and alert scrub");
        $finish;
    end
    initial begin
        repeat (4000000) @(posedge clk);
        $fatal(1,"SE Crypto deadline");
    end
endmodule
`default_nettype wire
