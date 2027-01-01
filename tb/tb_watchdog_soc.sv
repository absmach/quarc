// A firmware hang must restart the processor from ROM measurement.
`timescale 1ns/1ps
`default_nettype none
module tb_watchdog_soc;
    logic clk=0;
    always #20 clk = !clk;
    wire [2:0] led;
    quarc_top dut (
        .clk_25mhz(clk), .uart_rx(1'b1), .uart_tx(), .spi_sck(1'b0),
        .spi_mosi(1'b0), .spi_miso(), .spi_cs_n(1'b1), .led(led)
    );
    integer verdicts=0, low=0;
    always @(posedge clk) begin
        if (dut.verdict) verdicts <= verdicts+1;
        low <= dut.rst_n ? 0 : low+1;
        if (verdicts != 0 && !dut.por_n) $fatal(1,"FAIL: watchdog cleared cold state");
        if (dut.wdt_hold != 0 && (dut.rst_n || dut.confirmed || dut.data_gnt))
            $fatal(1,"FAIL: system active during watchdog reset");
    end
    task expire;
        begin
            @(negedge clk);
            // The image never services the watchdog. Model one that arms it.
            force dut.u_bus.u_timer.wdt_enable = 1;
            force dut.u_bus.u_timer.wdt_period = 50;
            force dut.u_bus.u_timer.wdt_count = 0;
            @(negedge clk);
            release dut.u_bus.u_timer.wdt_enable;
            release dut.u_bus.u_timer.wdt_period;
            release dut.u_bus.u_timer.wdt_count;
            repeat (3) @(negedge clk);
            if (dut.rst_n || dut.confirmed) $fatal(1,"FAIL: watchdog did not reset the CPU");
        end
    endtask
    initial begin
        wait(dut.confirmed && dut.rst_n); repeat (2000) @(negedge clk);
        if (verdicts != 1) $fatal(1,"FAIL: first boot");
        expire();
        repeat (12) @(negedge clk);
        if (dut.u_bus.u_timer.wdt_enable) $fatal(1,"FAIL: watchdog still armed");
        wait(dut.confirmed && dut.rst_n);
        if (verdicts != 2) $fatal(1,"FAIL: ROM was not measured again");
        repeat (2000) @(negedge clk);
        if (!dut.rst_n || led[2]) $fatal(1,"FAIL: restart did not hold");
        $display("PASS: watchdog reset, new ROM measurement and restart");
        $finish;
    end
    initial #120_000_000 $fatal(1,"TIMEOUT");
endmodule
`default_nettype wire
