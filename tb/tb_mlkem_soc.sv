// The firmware only handles public data. Compare sessions on the private
// side, independently of the success code the ROM prints over UART.
`timescale 1ns/1ps
`default_nettype none
module tb_mlkem_soc;
    logic clk = 0;
    always #33.333 clk = ~clk;
    wire uart_tx;
    quarc_top #(.BOOT_ROM_FILE("fw/boot_mlkem.hex")) dut (
        .clk_25mhz(clk), .uart_rx(1'b1), .uart_tx(uart_tx), .spi_sck(1'b0),
        .spi_mosi(1'b0), .spi_miso(), .spi_cs_n(1'b1), .led()
    );

    logic was_valid = 0;
    logic [255:0] first;
    integer sessions = 0, words = 0;
    wire [255:0] secret = dut.u_bus.session0 ^ dut.u_bus.session1;
    always @(posedge clk) if (dut.rst_n) begin
        was_valid <= dut.u_bus.session_valid;
        if (dut.u_bus.session_valid && !was_valid) begin
            if ($isunknown(secret) || secret == 0) $fatal(1,"FAIL: undefined session");
            if (sessions == 0) first <= secret;
            else if (secret !== first) $fatal(1,"FAIL: session mismatch");
            sessions <= sessions + 1;
        end
        if (dut.data_gnt && dut.data_we && dut.data_addr < 32'h10000000) begin
            if (dut.data_addr < 32'h14000 || dut.data_addr >= 32'h144a0)
                $fatal(1,"FAIL: unexpected memory write");
            if (dut.data_wdata !== dut.u_bus.u_kem.engine.pk[words] && words < 296)
                $fatal(1,"FAIL: non-public key data");
            if (words >= 296 && dut.data_wdata !== dut.u_bus.u_kem.engine.ct[words-296])
                $fatal(1,"FAIL: non-public ciphertext data");
            words <= words + 1;
        end
    end

    localparam real BitNs = 1.0e9 / 115200.0;
    logic [7:0] ch;
    logic [63:0] line = 0;
    initial forever begin
        @(negedge uart_tx);
        #(BitNs * 1.5);
        for (int i=0;i<8;i++) begin ch[i]=uart_tx; #(BitNs); end
        if (ch == 10) begin
            if (line !== "MLKEM OK" || sessions != 2 || words != 568)
                $fatal(1,"FAIL: %s, %d sessions, %d public words",line,sessions,words);
            $display("PASS: Ibex ML-KEM round trip, private sessions match, 568 public RAM writes");
            $finish;
        end
        line = {line[55:0],ch};
    end
    initial #200_000_000 $fatal(1,"TIMEOUT: no ML-KEM result");
endmodule
`default_nettype wire
