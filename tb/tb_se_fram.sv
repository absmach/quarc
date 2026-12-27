// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_se_fram;
`ifdef QUARC_SE_COMPACT
    localparam bit Compact = 1;
`else
    localparam bit Compact = 0;
`endif
`ifdef QUARC_SE_SKY130
    localparam bit OmitSlotZero = 1;
`else
    localparam bit OmitSlotZero = Compact;
`endif
    logic clk=0, miso=0;
    wire cs_n,sck,mosi,uart_tx;
    wire [2:0] led;
    always #20 clk=!clk;
    quarc_top #(.IBEX_REGFILE(OmitSlotZero ? 0 : 1), .Compact(Compact), .OmitSlotZero(OmitSlotZero)) dut (
        .clk_25mhz(clk),.uart_rx(1'b1),.uart_tx(uart_tx),.spi_sck(1'b0),
        .spi_mosi(1'b0),.spi_miso(),.spi_cs_n(1'b1),.led(led),
        .fram_cs_n(cs_n),.fram_sck(sck),.fram_mosi(mosi),.fram_miso(miso)
    );
    wire por=dut.u_storage.ready;
`include "tb/policy_fram_device.svh"

    integer burns=0, writes=0, cycles=0;
    always @(posedge clk) begin
        cycles <= cycles+1;
        if (!cs_n && cycles<6250) $fatal(1,"early CS");
        if (dut.u_storage.burn) burns <= burns+1;
        if (!dut.system_n && (dut.u_bus.instr_req || dut.boot_req || dut.rst_n))
            $fatal(1,"early execution");
        if (!dut.policy_ready || !dut.confirmed)
            if (dut.u_bus.kem_sel || dut.u_bus.session_valid || dut.lc_advance)
                $fatal(1,"early private access");
        if (dut.rst_n && dut.u_bus.lc_state!==2) $fatal(1,"lost Locked state");
        if (dut.confirmed && (dut.version_floor!==2 || dut.selector!==1 || burns!=1))
            $fatal(1,"premature confirmation");
    end
    always @(posedge cs_n) if (por && opcode==2) begin
        if (base<24 || base>40) $fatal(1,"unexpected F-RAM write");
        writes=writes+1;
    end
    task automatic banner;
        logic [79:0] expected;
        logic [7:0] value;
        expected = "QUARC v0\r\n";
        repeat(10) begin
            @(negedge uart_tx);
            #13021;
            for (int i=0;i<8;i++) begin
                value[i]=uart_tx;
                #8681;
            end
            if (value!==expected[79:72] || !uart_tx || !dut.confirmed)
                $fatal(1,"UART after confirmation");
            expected=expected<<8;
        end
    endtask
    task automatic restart;
        force dut.por_n = 0;
        repeat(4) @(negedge clk);
        release dut.por_n;
    endtask
    initial begin
        $readmemh("build/se-fram.mem",mem,0,47);
        wait(dut.system_n);
        if (dut.version_floor!==1) $fatal(1,"initial floor");
        // Reset after all three F-RAM writes but before OTP acceptance.
        wait(dut.u_storage.burn);
        @(negedge clk);
        restart();
        wait(dut.system_n);
        if (dut.version_floor!==1 || writes!=3 || burns!=0)
            $fatal(1,"premature OTP publication");
        wait(dut.confirmed);
        banner();
        @(negedge clk);
        if (writes!=6 || burns!=1) $fatal(1,"first publication");
        restart();
        wait(dut.confirmed);
        @(negedge clk);
        if (writes!=6 || burns!=1) $fatal(1,"same version wear");
        banner();
        // Replay the original secondary bank after a warm reset.
        for (int i=24;i<48;i++) mem[i]='1;
        restart();
        wait(dut.storage_error);
        repeat(12) @(negedge clk);
        if (!led[2] || dut.system_n || dut.rst_n || dut.boot_req || dut.confirmed)
            $fatal(1,"storage failure isolation");
        $display("PASS: standalone Ibex F-RAM boot, interrupted update, v2 UART, warm recovery and replay halt");
        $finish;
    end
    initial #100_000_000 $fatal(1,"timeout floor=%h error=%b boot=%b writes=%d",
        dut.version_floor,dut.policy_error,dut.boot_failed,writes);
endmodule
`default_nettype wire
