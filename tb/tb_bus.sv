// tb_bus.sv - data port behaviour of quarc_bus with a pipelined master
//
// The master holds a request until it is granted and may issue the next one in
// the following cycle, as Ibex does. Checks: peripheral writes never reach the
// RAM, each access reaches its device once, and every grant gets one response.
`default_nettype none
`timescale 1ns/1ps

module tb_bus;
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
    reg clk = 0, rst_n = 0;
    always #20 clk = ~clk;

    reg         req = 0, we = 0;
    reg  [3:0]  be = 4'hF;
    reg  [31:0] addr = 0, wdata = 0;
    wire        gnt, rvalid, err;
    wire [31:0] rdata, instr_data;
    reg instr_req = 0;
    reg [31:0] pc = 0;
    wire instr_valid, instr_err;

`ifdef QUARC_REGISTER_FETCH
    localparam RomFile = "fw/boot_crypto.hex";
    wire rom_req, rom_valid, rom_err, fetch_gnt, rom_gnt;
    wire [31:0] rom_addr, rom_data;
    quarc_fetch_stage stage (
        .clk, .live(rst_n), .req(instr_req), .addr(pc), .gnt(fetch_gnt),
        .valid(instr_valid), .err(instr_err), .data(instr_data),
        .rom_req, .rom_addr, .rom_valid, .rom_err, .rom_data
    );
`else
    localparam RomFile = "kat/sha3/sha3_256.txt";
`endif
    localparam integer Words = Compact ? 4096 : 8192;
    quarc_bus #(.Compact(Compact), .OmitSlotZero(OmitSlotZero), .BOOT_ROM_FILE(RomFile)) dut (
        .clk(clk), .rst_n(rst_n),
        .version_floor(32'd3), .image_version(32'd5), .boot_confirmed(1'b0), .boot_confirm(),
        .policy_ready(1'b1), .policy_done(1'b0), .policy_state(2'b0), .lc_advance(),
        .lc_transition(1'b0), .lc_authorized(1'b0), .lc_root_valid(1'b0),
        .lc_target(2'b0), .lc_done(), .lc_error(),
`ifdef QUARC_REGISTER_FETCH
        .instr_req(rom_req), .instr_addr(rom_addr), .instr_gnt(rom_gnt),
        .instr_rvalid(rom_valid), .instr_rdata(rom_data), .instr_err(rom_err),
`else
        .instr_req(instr_req), .instr_addr(pc), .instr_gnt(), .instr_rvalid(instr_valid),
        .instr_rdata(instr_data), .instr_err(instr_err),
`endif
        .data_req(req), .data_we(we), .data_be(be), .data_addr(addr), .data_wdata(wdata),
        .data_gnt(gnt), .data_rvalid(rvalid), .data_rdata(rdata), .data_err(err),
        .irq_timer(), .irq_external(), .wdt_rst(), .uart_tx(), .uart_rx(1'b1),
        .spi_sck(1'b0), .spi_mosi(1'b0), .spi_miso(), .spi_cs_n(1'b1), .led());

    // Devices may only see a request in the cycle it is granted
    integer strays = 0, grants = 0, responses = 0, errs = 0;
    reg [31:0] last;
    always @(posedge clk) if (rst_n) begin
        if ((dut.u_uart.bus_req || dut.u_timer.bus_req || dut.u_ntt.bus_req || dut.u_data_ram.req) && !gnt)
            strays = strays + 1;
        if (req && gnt) grants = grants + 1;
        if (rvalid) begin responses = responses + 1; last = rdata; end
        if (err) errs = errs + 1;
    end

    // Leaves req high, so calls in a row are back to back
    task issue(input w, input [31:0] a, input [31:0] d);
        integer n;
        begin
            req = 1; we = w; addr = a; wdata = d; n = 0;
            #1;
            while (!gnt && n < 5000) begin @(negedge clk); #1; n = n + 1; end
            if (!gnt) $fatal(1,"FAIL: no grant for %h", a);
            @(negedge clk);
        end
    endtask
    task idle;   // wait for the outstanding response; we/addr/wdata keep their value
        integer n;
        begin
            req = 0; n = 0;
            while (responses != grants && n < 5000) begin @(negedge clk); n = n + 1; end
            if (responses != grants) $fatal(1,"FAIL: %0d grants, %0d responses", grants, responses);
        end
    endtask
    task rd(input [31:0] a, output [31:0] d); begin issue(0, a, 0); idle; d = last; end endtask

    localparam [31:0] RAM = 32'h0001_4000, SHA = 32'h1000_0000, NTT = 32'h1000_0800,
                      UART = 32'h2000_0100, TIMER = 32'h2000_0200;
    integer    i, errors = 0;
    reg [31:0] v;

    // Check the decoder directly, independently of the CPU's PMP settings.
    task fetch(input [31:0] a, input fault);
        begin
            instr_req = 1; pc = a;
`ifdef QUARC_REGISTER_FETCH
            #1;
            if (!fetch_gnt) $fatal(1,"missing fetch grant");
            @(negedge clk);
            instr_req = 0;
            pc = ~a;
            #1;
            if (instr_valid || !rom_gnt || rom_addr !== a) $fatal(1,"fetch staging");
`endif
            @(negedge clk);
            if (instr_valid !== 1 || instr_err !== fault ||
                (fault && instr_data !== 32'h0000_0013))
                $fatal(1, "FAIL: fetch %h", a);
`ifdef QUARC_REGISTER_FETCH
            if (!fault && instr_data !== dut.u_boot_rom.mem[a[14:2]])
                $fatal(1,"wrong instruction at %h",a);
`endif
            instr_req = 0;
        end
    endtask
    task denied(input w, input [31:0] a);
        begin
            issue(w, a, 32'hDEADBEEF);
            if (rvalid !== 1 || err !== 1 || rdata !== 0)
                $fatal(1, "FAIL: expected access fault at %h", a);
        end
    endtask

    initial begin
        repeat (4) @(negedge clk);
        rst_n = 1;
        @(negedge clk);
        for (i = 0; i < Words; i = i + 1) issue(1, RAM + 4*i, 32'hA5000000 + i);
        idle;

        // Interleave accesses to distinct macros at the same row.
        for (i = 0; i < Words; i = i + 512) begin
            be = 4'b0101;
            issue(1, RAM + 4*i, 32'h11223344);
            be = 4'hf;
            rd(RAM + 4*i, v);
            if (v !== ((32'hA5000000 + i) & 32'hff00ff00 | 32'h00220044))
                $fatal(1, "byte write failed at %d", i);
            issue(1, RAM + 4*i, 32'hA5000000 + i);
        end
        idle;
        // SHA3-256("abc") with other devices accessed right behind each SHA-3
        // access, while it is still waiting
        for (i = 0; i < 5; i = i + 1) issue(1, SHA + 32'h2C, 32'h1234567 * (i + 1));
        issue(1, SHA + 32'h08, 0);
        issue(1, SHA + 32'h14, 3);
        issue(1, SHA + 32'h0C, 32'h00636261);
        issue(1, NTT + 32'h08, 32'h123);
        issue(0, SHA + 32'h10, 0);
        issue(1, TIMER + 32'h18, 32'h5000);
        issue(1, UART + 32'h0C, 32'd217);
        issue(0, SHA + 32'h10, 0);
        issue(1, RAM + 32'h40, 32'hA5000010);
        idle;
        rd(SHA + 32'h10, v);
        if (v !== 32'h2D175C04) begin errors = errors + 1; $display("FAIL: digest word 2 is %h", v); end
        rd(32'h5000_0000, v);          // unmapped
        if (errs != 1) begin errors = errors + 1; $display("FAIL: %0d bus errors, expected 1", errs); end
        if (Compact) begin
            denied(0, RAM + 16384);
            denied(1, RAM + 16384);
            denied(0, RAM + 32764);
            denied(1, RAM + 32764);
            idle;
        end
        fetch(32'h7FFC, 0);
        fetch(32'h8000, 1);
        fetch(RAM, 1);
        fetch(32'h0002_0000, 1);
        fetch(0, 0);
        denied(1, 0);
        denied(0, 32'h8000);
        denied(0, 32'h0002_0000);
        denied(1, 32'h0002_0FFC);
        denied(0, SHA + 32'h900);
        denied(1, SHA + 32'h700);
        denied(1, SHA + 32'h704);
        denied(1, SHA + 32'h708);
        denied(0, SHA + 32'h70c);
        rd(SHA + 32'h700, v);
        if (v !== 3) $fatal(1,"FAIL: version floor");
        rd(SHA + 32'h704, v);
        if (v !== 5) $fatal(1,"FAIL: measured version");
        denied(1, SHA + 32'h600);
        denied(0, SHA + 32'h604);
        rd(SHA + 32'h600, v);
        if (v !== 0 || err) $fatal(1,"FAIL: lifecycle status");
        denied(1, UART + 32'h10000);
        denied(0, SHA + 32'h10000);
        denied(0, 32'h2000_0000);
        idle;
        // A write request that is never made must not write either
        we = 1; addr = RAM + 32'h100; wdata = 32'hDEADBEEF;
        repeat (3) @(negedge clk);

        for (i = 0; i < Words; i = i + 1) begin
            rd(RAM + 4*i, v);
            if (v !== 32'hA5000000 + i) begin
                errors = errors + 1;
                if (errors < 6) $display("FAIL: RAM %h changed to %h", RAM + 4*i, v);
            end
        end
        if (strays != 0) begin errors = errors + 1; $display("FAIL: %0d requests seen without a grant", strays); end
        if (errors == 0) $display("PASS: bus");
        else             $fatal(1,"FAIL: %0d errors", errors);
        $finish;
    end
endmodule
`default_nettype wire
