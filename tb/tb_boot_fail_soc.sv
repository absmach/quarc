// Exercise the complete boot bus and sponge. Only raise the floor for
// the last test so version policy cannot hide a digest-check failure.
`timescale 1ns/1ps
`default_nettype none
module tb_boot_fail_soc;
    logic clk=0;
    always #20 clk = !clk;
    wire [2:0] led;
    quarc_top dut (
        .clk_25mhz(clk), .uart_rx(1'b1), .uart_tx(), .spi_sck(1'b0),
        .spi_mosi(1'b0), .spi_miso(), .spi_cs_n(1'b1), .led(led)
    );
    integer measured = 0;
    always @(posedge clk) if (dut.por_n) begin
        if (dut.rst_n !== 0 || dut.u_bus.instr_req !== 0 || dut.data_req !== 0 ||
            dut.boot_confirm || dut.confirmed) $fatal(1,"FAIL: unverified execution");
        if (dut.boot_req && dut.bus_gnt && !dut.boot_we && dut.boot_addr < 32768) begin
            if (dut.boot_addr !== measured*4) $fatal(1,"FAIL: ROM read order");
            measured <= measured + 1;
        end
    end else measured <= 0;

    task automatic reject(input logic match_expected);
        begin
            wait(dut.verdict);
            if (dut.verified !== match_expected || measured != 8192)
                $fatal(1,"FAIL: digest verdict, words=%d",measured);
            repeat (12) @(negedge clk);
            if (!dut.boot_failed || !dut.rejected || led[2] !== 1 || dut.version_floor !== (match_expected ? 32'hffff_ffff : 32'd1))
                $fatal(1,"FAIL: missing boot halt");
            force dut.por_n = 0;
            repeat (4) @(negedge clk);
            release dut.por_n;
        end
    endtask
    initial begin
        @(negedge clk);
        dut.u_bus.u_boot_rom.mem[0] ^= 1;
        reject(0);
        dut.u_bus.u_boot_rom.mem[0] ^= 1;
        dut.u_bus.u_boot_rom.mem[8191] ^= 32'h8000_0000;
        reject(0);
        dut.u_bus.u_boot_rom.mem[8191] ^= 32'h8000_0000;
        dut.pin_words[0] ^= 32'h8000_0000;
        reject(0);
        dut.pin_words[0] ^= 32'h8000_0000;
        dut.bank0 = {~34'h0_ffff_ffff,34'h0_ffff_ffff};
        reject(1);

        $display("PASS: corrupt ROM, padding, version and obsolete image kept Ibex in reset");
        $finish;
    end
    initial #100_000_000 $fatal(1,"TIMEOUT: no boot verdict");
endmodule
`default_nettype wire
