// Machine timer and watchdog, including attempts to disarm the watchdog.
`timescale 1ns/1ps
`default_nettype none
module tb_timer;
    logic clk=0, rst_n=0, req=0, we=0;
    always #5 clk = !clk;
    logic [7:0] addr=0;
    logic [31:0] wdata=0, v;
    wire [31:0] rdata;
    wire ack, irq, wdt;
    timer #(.CLK_FREQ(1000), .WDT_DEFAULT(40)) dut (.clk, .rst_n, .bus_req(req), .bus_we(we),
        .bus_addr(addr), .bus_wdata(wdata), .bus_rdata(rdata), .bus_ack(ack),
        .timer_irq(irq), .wdt_rst(wdt));
    integer fired=0, cycle=0, stamp=0;
    always @(posedge clk) begin
        cycle <= cycle+1;
        if (wdt) begin fired <= fired+1; stamp <= cycle; end
    end
    task bus(input w, input [7:0] a, input [31:0] d);
        begin
            req=1; we=w; addr=a; wdata=d; #1;
            if (!ack) $fatal(1,"no acknowledge");
            @(negedge clk);
            req=0; we=0; addr=8'hff; #1; v=rdata;
        end
    endtask
    task read_is(input [7:0] a, input [31:0] d);
        begin bus(0,a,0); if (v !== d) $fatal(1,"reg %h is %h, expected %h",a,v,d); end
    endtask
    task reset; begin rst_n=0; repeat(2) @(negedge clk); rst_n=1; fired=0; end endtask
    integer begun;
    initial begin
        reset();
        // Comparator: both halves, equality, carry and no early interrupt.
        read_is(8,32'hffffffff); read_is(12,32'hffffffff);
        if (irq) $fatal(1,"interrupt after reset");
        bus(1,4,32'h7); bus(1,0,32'hfffffff0);
        bus(1,12,32'h8); bus(1,8,32'h0000_0004);
        read_is(12,8); read_is(8,4);
        while (dut.mtime < 64'h8_0000_0004) begin
            if (irq) $fatal(1,"early interrupt at %h",dut.mtime);
            @(negedge clk);
        end
        if (!irq || dut.mtime != 64'h8_0000_0004) $fatal(1,"interrupt not at equality");
        read_is(4,8); bus(0,0,0);
        if (v < 4 || v > 32) $fatal(1,"counter low word %h",v);
        bus(1,12,32'h9); if (irq) $fatal(1,"interrupt not released");
        bus(0,8'h10,0); if (v) $fatal(1,"write-only register reads %h",v);
        // Off by default.
        repeat (200) @(negedge clk);
        if (fired) $fatal(1,"watchdog without enable");
        bus(1,8'h14,0); repeat (100) @(negedge clk);
        if (fired) $fatal(1,"watchdog enabled by zero");
        // Exact period, then a kick holds it off.
        bus(1,8'h14,1); begun=cycle;
        wait(fired==1); if (stamp-begun != 41) $fatal(1,"default period %0d",stamp-begun);
        begun=stamp; wait(fired==2); if (stamp-begun != 41) $fatal(1,"repeat period %0d",stamp-begun);
        repeat (20) begin repeat (30) @(negedge clk); bus(1,8'h10,0); end
        if (fired != 2) $fatal(1,"kick ignored");
        // Reads, disabling, a longer period and other writes do not help.
        begun=cycle;
        bus(0,8'h10,0); bus(1,8'h14,0); bus(1,8'h18,100000);
        while (fired==2 && cycle-begun < 60) bus(1,8,0);
        if (fired != 3) $fatal(1,"watchdog was held off");
        bus(1,8'h10,0); begun=cycle; wait(fired==4);
        if (stamp-begun > 42) $fatal(1,"period changed while enabled");
        reset();
        bus(1,8'h18,7); bus(1,8'h14,1); begun=cycle;
        wait(fired==1); if (stamp-begun != 8) $fatal(1,"programmed period %0d",stamp-begun);
        reset(); repeat (100) @(negedge clk);
        if (fired || wdt) $fatal(1,"reset did not stop the watchdog");
        $display("PASS: timer compare, watchdog period, kicks and lock");
        $finish;
    end
    initial #200000 $fatal(1,"TIMEOUT");
endmodule
`default_nettype wire
