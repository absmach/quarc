// Reboot real Ibex firmware on either side of the storage commit point.
`timescale 1ns/1ps
`default_nettype none
module tb_policy_soc;
    logic clk=0;
    always #20 clk = !clk;
    wire [2:0] led;
    quarc_top #(.BOOT_PIN_FILE("build/boot-v2.hex.pin")) dut (
        .clk_25mhz(clk), .uart_rx(1'b1), .uart_tx(), .spi_sck(1'b0),
        .spi_mosi(1'b0), .spi_miso(), .spi_cs_n(1'b1), .led(led)
    );
    integer writes=0, switches=0;
    always @(posedge clk) begin
        if (dut.selector_we) switches <= switches+1;
        if (|dut.bank_we) writes <= writes+1;
        if (!dut.system_n && (dut.u_bus.instr_req || dut.boot_req || dut.rst_n))
            $fatal(1,"FAIL: execution before policy recovery");
        if (!dut.policy_ready || !dut.confirmed) begin
            if (dut.u_bus.kem_sel || dut.u_bus.session_valid || dut.lc_advance)
                $fatal(1,"FAIL: private access before confirmation");
        end
        if (dut.rst_n && dut.u_bus.lc_state !== 2)
            $fatal(1,"FAIL: lost locked state");
        if (dut.confirmed && dut.store_ready && (dut.version_floor !== 2 || !dut.selector[0]))
            $fatal(1,"FAIL: confirmation before publication");
    end

    task automatic restart;
        force dut.por_n = 0;
        repeat(4) @(negedge clk);
        release dut.por_n;
    endtask
    task automatic recovered(input logic [31:0] minimum);
        wait(dut.system_n);
        @(negedge clk);
        if (!dut.policy_ready || dut.version_floor !== minimum ||
            dut.policy_state !== 2 || dut.u_bus.lc_state !== 2 || dut.confirmed)
            $fatal(1,"FAIL: bad state on recovery");
    endtask
    task automatic halted;
        repeat(12) @(negedge clk);
        if (!dut.store_fault || !led[2] || dut.system_n || dut.rst_n ||
            dut.boot_req || dut.bank_we || dut.selector_we)
            $fatal(1,"FAIL: storage fault did not halt");
    endtask

    initial begin
        @(negedge clk);
        // Provision the model with a locked device at version one.
        dut.bank0 = {~34'h2_0000_0001,34'h2_0000_0001};
        recovered(1);
        // Interrupt after staging the new version, before publication.
        wait(dut.selector_we);
        @(negedge clk);
        restart();
        recovered(1);
        if (writes != 1 || switches != 0) $fatal(1,"FAIL: early commit");

        // Interrupt immediately after publication, before acknowledgement.
        wait(dut.selector[0]);
        @(negedge clk);
        restart();
        recovered(2);
        wait(dut.confirmed);
        @(negedge clk);
        if (writes != 2 || switches != 1 || !dut.policy_ready)
            $fatal(1,"FAIL: unexpected store wear");

        // A bad selected bank must never cause fallback to the old record.
        dut.bank1[2] = !dut.bank1[2];
        halted();
        restart();
        halted();
        dut.selector = 0;
        restart();
        halted();
        $display("PASS: locked boot, interrupted confirmation, durable floor and corrupt storage halt");
        $finish;
    end
    initial #100_000_000 $fatal(1,"TIMEOUT: no policy recovery");
endmodule
`default_nettype wire
