// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_se_admission;
    logic clk=0;
    always #20 clk = !clk;
    wire eligible, fault, miso;
    quarc_top dut (
        .clk_25mhz(clk), .uart_rx(1'b1), .uart_tx(), .led(),
        .spi_sck(1'b0), .spi_mosi(1'b0), .spi_miso(miso), .spi_cs_n(1'b1),
        .se_eligible_o(eligible), .se_fault_o(fault)
    );

    task automatic tick;
        @(negedge clk);
    endtask
    always @(posedge clk) begin
        if (eligible && (!dut.rst_n || !dut.confirmed || !dut.policy_ready ||
                dut.policy_state!=2 || dut.u_bus.lc_state!=2 || fault))
            $fatal(1,"premature admission");
        if (miso!==0) $fatal(1,"unexpected host output");
    end

    initial begin : scenario
        tick();
        if (!$test$plusargs("mfg"))
            dut.bank0 = {~34'h2_0000_0001,34'h2_0000_0001};
        if ($test$plusargs("corrupt")) begin
            dut.bank0[0] = !dut.bank0[0];
            wait(dut.store_fault);
            repeat (8) tick();
            if (!fault || eligible || dut.rst_n) $fatal(1,"bad policy admitted");
            $display("PASS corrupt policy keeps SE admission closed");
            $finish;
            disable scenario;
        end
        if ($test$plusargs("badrom")) begin
            dut.pin_words[1] = ~dut.pin_words[1];
            wait(dut.boot_failed);
            repeat (8) tick();
            if (!fault || eligible || dut.rst_n) $fatal(1,"bad image admitted");
            $display("PASS rejected image keeps SE admission closed");
            $finish;
            disable scenario;
        end
        wait(dut.confirmed);
        tick();
        if (eligible) $fatal(1,"missing qualification cycle");
        repeat (4) tick();
        if ($test$plusargs("mfg")) begin
            if (eligible || fault || dut.policy_state!=0) $fatal(1,"manufacturing admission");
            $display("PASS manufacturing stays isolated after boot");
            $finish;
            disable scenario;
        end
        if (!eligible || fault) $fatal(1,"locked gate did not open");
        force dut.lc_transition = 1'b1;
        #1;
        if (eligible) $fatal(1,"transition did not revoke");
        tick();
        release dut.lc_transition;
        #1;
        if (eligible) $fatal(1,"transition release reopened immediately");
        repeat (3) tick();
        if (!eligible || fault) $fatal(1,"qualification after rejected transition");
        force dut.se_cpu_alert = 3'b010;
        #1;
        if (eligible || !fault) $fatal(1,"alert did not revoke");
        tick();
        release dut.se_cpu_alert;
        repeat (8) tick();
        if (eligible || !fault || |dut.se_cpu_alert) $fatal(1,"alert did not latch");
        $display("PASS measured Ibex boot, locked policy, transition and sticky CPU alert");
        $finish;
    end
    initial #100_000_000 $fatal(1,"SE admission timeout");
endmodule
`default_nettype wire
