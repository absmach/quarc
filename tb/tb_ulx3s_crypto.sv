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
    // Inject only at the board-side interface, after a real command.
    logic injected = 0;
    initial begin
        if ($test$plusargs("bad_status")) begin
            wait (dut.irq && dut.enable && dut.addr == 4);
            @(negedge clk);
            force dut.result = 32'h0127_000a; // one public word short
            injected = 1;
        end else if ($test$plusargs("timeout")) begin
            wait (dut.soc.service_pending && dut.soc.confirmed && dut.soc.u_bus.u_kem.start);
            @(negedge clk);
            force dut.timeout_fault = 1;
            injected = 1;
        end
    end
    initial begin
        wait (led == 3'b100 || led == 3'b010);
        if (injected != ($test$plusargs("bad_status") || $test$plusargs("timeout")))
            $fatal(1,"expected fault injection");
        if (led != (injected ? 3'b100 : 3'b010) || reports != (injected ? 0 : 3) || dut.grant)
            $fatal(1,"fixture failure after %0d reports",reports);
        repeat (8) @(posedge clk);
        if (dut.soc.rst_n || dut.soc.u_bus.session_valid || dut.irq)
            $fatal(1,"grant still live");
        if (injected) $display("PASS: ULX3S Crypto failure LED and grant revocation");
        else $display("PASS: ULX3S Crypto APB loopback, session match and grant revocation in %0d clocks",
                      dut.elapsed);
        $finish;
    end
    initial #700_000_000 $fatal(1,"fixture timeout");
endmodule
`default_nettype wire
