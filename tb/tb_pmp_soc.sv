// tb_pmp_soc.sv - memory protection on the full SoC
//
// boot_pmp.S attacks the protection and reports over the UART. This bench also
// watches the CPU's bus. A blocked data access must never leave the CPU. Ibex
// does send out blocked fetches and then refuses to execute the answer, so for
// those the bus must answer with its filler NOP, never with memory contents.
`timescale 1ns/1ps

module tb_pmp_soc;
    reg clk = 1'b0;
    always #20 clk = ~clk;
    wire       uart_tx, spi_miso;
    wire [2:0] led;

    quarc_top #(.BOOT_ROM_FILE("fw/boot_pmp.hex")) dut (
        .clk_25mhz(clk), .uart_rx(1'b1), .uart_tx(uart_tx), .spi_sck(1'b0),
        .spi_mosi(1'b0), .spi_miso(spi_miso), .spi_cs_n(1'b1), .led(led));

    integer escapes = 0;
    reg     outside = 0;   // fetch outside the ROM in the previous cycle
    wire [31:0] a = dut.cpu_addr;
    wire in_rom = (a < 32'h8000), in_ram = (a >= 32'h14000 && a < 32'h1C000),
         in_io  = (a[31:12] == 20'h10000 || a[31:12] == 20'h20000);
    // A grant belongs to the captured request. Check that Ibex still
    // presents the corresponding operation when the device accepts it.
    always @(posedge clk) if (dut.rst_n) begin
        if (dut.cpu_gnt !== dut.data_gnt)
            $fatal(1, "FAIL: grant mismatch");
        if (dut.data_req && (!dut.cpu_req ||
            {dut.data_we, dut.data_be, dut.data_addr, dut.data_wdata} !==
            {dut.cpu_we, dut.cpu_be, dut.cpu_addr, dut.cpu_we ? dut.cpu_wdata : 32'b0}))
            $fatal(1, "FAIL: registered data request mismatch");
    end
    always @(posedge clk) if (dut.rst_n) begin
        if (dut.cpu_req && !(in_ram || in_io || (in_rom && !dut.cpu_we))) begin
            escapes = escapes + 1;
            if (escapes < 5) $display("FAIL: %s %h reached the bus", dut.cpu_we ? "write" : "read", a);
        end
        outside <= dut.instr_req && dut.instr_addr >= 32'h8000;
        if (outside && (!dut.instr_rvalid || !dut.instr_err || dut.instr_rdata != 32'h0000_0013)) begin
            escapes = escapes + 1;
            $display("FAIL: a fetch outside the ROM returned %h", dut.instr_rdata);
        end
    end

    localparam real BIT_NS = 1.0e9 / 115200.0;
    reg [7:0]  b;
    reg [71:0] line = 0;
    integer    i;
    initial begin
        forever begin
            @(negedge uart_tx);
            #(BIT_NS * 1.5);
            for (i = 0; i < 8; i = i + 1) begin b[i] = uart_tx; #(BIT_NS); end
            if (b == "\n") begin
                if (line[47:0] == "PMP OK" && escapes == 0) $display("PASS: memory protection holds");
                else $display("FAIL: firmware says \"%s\", %0d accesses escaped", line, escapes);
                $finish;
            end
            line = {line[63:0], b};
        end
    end
    initial begin #20_000_000; $display("FAIL: no result from the firmware"); $finish; end
endmodule
