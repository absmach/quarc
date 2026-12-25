// bus.sv - Wishbone-lite system bus and peripheral instantiation
// Phase 0: Boot ROM (instr port), UART + timer (data port). All other
// peripherals are stubs returning bus_err for data accesses.
//
// Address map enforced here:
//   0x0000_0000 .. 0x0000_3FFF   Boot ROM        (R-X)
//   0x0000_4000 .. 0x0001_3FFF   Firmware IRAM   (Phase 1+)
//   0x0001_4000 .. 0x0001_7FFF   Data RAM        (Phase 1+)
//   0x0002_0000 .. 0x0002_0FFF   Key store       (Phase 4+)
//   0x1000_0000 .. 0x1000_05FF   Crypto MMIO     (Phase 1+)
//   0x2000_0000 .. 0x2000_00FF   SPI slave       (Phase 7)
//   0x2000_0100 .. 0x2000_01FF   UART
//   0x2000_0200 .. 0x2000_02FF   Timer / WDT
//   0x3000_0000 .. 0x3000_001F   Lifecycle       (Phase 6)
//   0x3000_0100 .. 0x3000_011F   Rollback ctr    (Phase 6)
//
// Bus protocol (Ibex memory interface):
//   * master asserts req (with addr/we/be/wdata)
//   * slave asserts gnt the same cycle, unless a SHA-3 access is pending
//   * slave asserts rvalid one cycle later (SHA-3: when it is ready), with
//     rdata for reads
//   * data_err follows the same timing as rvalid

`default_nettype none
`timescale 1ns/1ps

module quarc_bus #(
    parameter BOOT_ROM_FILE = "fw/boot.hex",
    parameter int CLK_FREQ  = 20_000_000
) (
    input  wire         clk,
    input  wire         rst_n,

    // Ibex instruction port
    input  wire         instr_req,
    input  wire  [31:0] instr_addr,
    output logic        instr_gnt,
    output logic        instr_rvalid,
    output logic [31:0] instr_rdata,

    // Ibex data port
    input  wire         data_req,
    input  wire         data_we,
    input  wire  [3:0]  data_be,
    input  wire  [31:0] data_addr,
    input  wire  [31:0] data_wdata,
    output logic        data_gnt,
    output logic        data_rvalid,
    output logic [31:0] data_rdata,
    output logic        data_err,

    // Interrupts to Ibex
    output logic        irq_timer,
    output logic        irq_external,

    // Pins
    output logic        uart_tx,
    input  wire         uart_rx,
    input  wire         spi_sck,
    input  wire         spi_mosi,
    output logic        spi_miso,
    input  wire         spi_cs_n,
    output logic [2:0]  led
);

    // ── Grant ────────────────────────────────────────────────────────────────
    // A SHA-3 request is accepted into a register and answered when the core is
    // ready; until then no other data request is granted. The grant must not
    // depend on the address, which arrives late in the cycle from the CPU adder.
    // Devices are selected with data_gnt, not data_req: a request that is still
    // waiting must not reach them.
    logic        sha3_sel, sha3_gnt;
    logic         sha3_pend, sha3_we;
    logic  [7:0]  sha3_addr;
    logic  [31:0] sha3_wdata;
    assign instr_gnt = instr_req;
    assign data_gnt  = data_req && !sha3_pend;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sha3_pend  <= 1'b0;
            sha3_we    <= 1'b0;
            sha3_addr  <= 8'h0;
            sha3_wdata <= 32'h0;
        end else if (data_gnt && sha3_sel) begin
            sha3_pend  <= 1'b1;
            sha3_we    <= data_we;
            sha3_addr  <= data_addr[7:0];
            sha3_wdata <= data_we ? data_wdata : 32'h0;
        end else if (sha3_gnt) begin
            sha3_pend  <= 1'b0;
            sha3_wdata <= 32'h0;
        end
    end

    // ── Instruction port: route to Boot ROM ──────────────────────────────────
    // The data port also maps the ROM region (read-only) so C firmware can
    // read its .rodata/.data constants from memory instead of immediates.
    wire        rom_instr_req   = instr_req && (instr_addr[31:16] == 16'h0000);
    wire        rom_data_req    = data_gnt && !data_we && (data_addr[31:16] == 16'h0000);
    logic        rom_instr_rvalid;
    logic [31:0] rom_instr_rdata;
    logic        rom_data_rvalid;
    logic [31:0] rom_data_rdata;

    boot_rom #(.ROM_FILE(BOOT_ROM_FILE)) u_boot_rom (
        .clk         (clk),
        .rst_n       (rst_n),
        .instr_req   (rom_instr_req),
        .instr_addr  (instr_addr),
        .instr_rvalid(rom_instr_rvalid),
        .instr_rdata (rom_instr_rdata),
        .data_req    (rom_data_req),
        .data_addr   (data_addr),
        .data_rvalid (rom_data_rvalid),
        .data_rdata  (rom_data_rdata)
    );

    // Track unmapped instruction fetches: deliver a bubble (rvalid+rdata=0)
    // one cycle later so Ibex doesn't hang. Real fault handling lands in
    // Phase 6 with PMP.
    logic instr_unmapped_q;
    always_ff @(posedge clk) begin
        if (!rst_n)
            instr_unmapped_q <= 1'b0;
        else
            instr_unmapped_q <= instr_req && (instr_addr[31:16] != 16'h0000);
    end

    always_comb begin
        instr_rvalid = rom_instr_rvalid || instr_unmapped_q;
        instr_rdata  = rom_instr_rvalid ? rom_instr_rdata : 32'h0000_0013; // NOP (addi x0,x0,0)
    end

    // ── Data port decode ─────────────────────────────────────────────────────
    // High-level decode by addr[31:24]:
    //   0x10 -> crypto region (Keccak/SHA-3 at 0x1000_0000)
    //   0x20 -> peripheral region (SPI/UART/Timer)
    //   else -> bus_err
    // Within each region, addr[15:8] selects the device.
    wire data_crypto_sel = (data_addr[31:24] == 8'h10);
    wire data_periph_sel = (data_addr[31:24] == 8'h20);
    wire data_ram_sel    = (data_addr[31:16] == 16'h0001) && (data_addr[15:14] == 2'b01 || data_addr[15:14] == 2'b10);
    wire data_rom_sel    = (data_addr[31:16] == 16'h0000) && !data_we;
    wire uart_sel        = data_periph_sel && (data_addr[15:8] == 8'h01);
    wire timer_sel       = data_periph_sel && (data_addr[15:8] == 8'h02);
    wire spi_sel         = data_periph_sel && (data_addr[15:8] == 8'h00);
    assign sha3_sel      = data_crypto_sel && (data_addr[15:8] == 8'h00);
    wire trng_sel        = data_crypto_sel && (data_addr[15:8] == 8'h05);
    wire ntt_sel         = data_crypto_sel && (data_addr[15:8] == 8'h08);
    wire mlkem_sel       = data_crypto_sel && (data_addr[15:8] == 8'h09);

    // Local 8-bit register offset for each peripheral
    wire [7:0] periph_addr = data_addr[7:0];

    // ── UART ─────────────────────────────────────────────────────────────────
    logic        uart_ack;
    logic [31:0] uart_rdata;
    logic        uart_irq;

    uart #(.CLK_FREQ(CLK_FREQ)) u_uart (
        .clk       (clk),
        .rst_n     (rst_n),
        .bus_req   (data_gnt && uart_sel),
        .bus_we    (data_we),
        .bus_addr  (periph_addr),
        .bus_wdata (data_wdata),
        .bus_rdata (uart_rdata),
        .bus_ack   (uart_ack),
        .uart_tx   (uart_tx),
        .uart_rx   (uart_rx),
        .irq_rx    (uart_irq)
    );

    // ── Timer ────────────────────────────────────────────────────────────────
    logic        timer_ack;
    logic [31:0] timer_rdata;
    logic        timer_irq;
    logic        wdt_rst;

    timer #(.CLK_FREQ(CLK_FREQ), .WDT_DEFAULT(CLK_FREQ / 10)) u_timer (
        .clk       (clk),
        .rst_n     (rst_n),
        .bus_req   (data_gnt && timer_sel),
        .bus_we    (data_we),
        .bus_addr  (periph_addr),
        .bus_wdata (data_wdata),
        .bus_rdata (timer_rdata),
        .bus_ack   (timer_ack),
        .timer_irq (timer_irq),
        .wdt_rst   (wdt_rst)
    );

    assign irq_timer    = timer_irq;

    // NTT wires (declared before use in irq_external)
    logic        ntt_ack;
    logic [31:0] ntt_rdata;
    logic        ntt_irq;

    // ── SHA-3 / SHAKE (base 0x1000_0000) ─────────────────────────────────────
    // Masked core. It withholds sha3_gnt while it is working.
    logic [31:0] sha3_rdata;
    logic        sha3_irq;

    sha3_masked u_sha3 (
        .clk       (clk),
        .rst_n     (rst_n),
        .bus_req   (sha3_pend),
        .bus_we    (sha3_we),
        .bus_addr  (sha3_addr),
        .bus_wdata (sha3_wdata),
        .bus_gnt   (sha3_gnt),
        .bus_rdata (sha3_rdata),
        .irq_done  (sha3_irq)
    );

    // ── NTT (base 0x1000_0800) ───────────────────────────────────────────────
    ntt u_ntt (
        .clk       (clk),
        .rst_n     (rst_n),
        .bus_req   (data_gnt && ntt_sel),
        .bus_we    (data_we),
        .bus_addr  (data_addr[7:0]),
        .bus_wdata (data_wdata),
        .bus_rdata (ntt_rdata),
        .bus_ack   (ntt_ack),
        .c_req     (1'b0), .c_we(1'b0), .c_addr(8'h00), .c_wdata(32'h0),
        .c_rdata   (), .c_ack(),
        .irq_done  (ntt_irq)
    );

    // ── TRNG (base 0x1000_0500) ──────────────────────────────────────────────
    logic        noise_en, noise, trng_irq;
    logic [31:0] trng_rdata;

    noise_source u_noise (.clk(clk), .en(noise_en), .noise(noise));

    trng u_trng (
        .clk        (clk),
        .rst_n      (rst_n),
        .noise_en   (noise_en),
        .noise      (noise),
        .bus_req    (data_gnt && trng_sel),
        .bus_we     (data_we),
        .bus_addr   (data_addr[7:0]),
        .bus_wdata  (data_wdata),
        .bus_rdata  (trng_rdata),
        .irq_health (trng_irq)
    );
    assign irq_external = uart_irq | sha3_irq | ntt_irq | trng_irq;

    // ── Data RAM (0x0001_4000, 16 KiB) ────────────────────────────────────────
    logic        ram_rvalid;
    logic [31:0] ram_rdata;

    data_ram u_data_ram (
        .clk    (clk),
        .rst_n  (rst_n),
        .req    (data_gnt && data_ram_sel),
        .we     (data_we),
        .be     (data_be),
        .addr   (data_addr),
        .wdata  (data_wdata),
        .rvalid (ram_rvalid),
        .rdata  (ram_rdata)
    );

    // ── SPI slave (stub for Phase 0) ─────────────────────────────────────────
    // Tie outputs so the pins are driven; module gets implemented in Phase 7.
    assign spi_miso = 1'b0;
    wire   spi_unused = &{1'b0, spi_sck, spi_mosi, spi_cs_n};

    // ── Data response mux ────────────────────────────────────────────────────
    // Latch which device responded so we can mux rdata one cycle later.
    logic uart_sel_q, timer_sel_q, spi_sel_q, trng_sel_q, ntt_sel_q, mlkem_sel_q, ram_sel_q, rom_sel_q, unmapped_q, was_read_q;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            uart_sel_q  <= 1'b0;
            timer_sel_q <= 1'b0;
            spi_sel_q   <= 1'b0;
            trng_sel_q  <= 1'b0;
            ntt_sel_q   <= 1'b0;
            mlkem_sel_q <= 1'b0;
            ram_sel_q   <= 1'b0;
            rom_sel_q   <= 1'b0;
            unmapped_q  <= 1'b0;
            was_read_q  <= 1'b0;
        end else if (data_gnt) begin
            uart_sel_q  <= uart_sel;
            timer_sel_q <= timer_sel;
            spi_sel_q   <= spi_sel;
            trng_sel_q  <= trng_sel;
            ntt_sel_q   <= ntt_sel;
            mlkem_sel_q <= mlkem_sel;
            ram_sel_q   <= data_ram_sel;
            rom_sel_q   <= data_rom_sel;
            unmapped_q  <= !data_periph_sel && !data_crypto_sel && !data_ram_sel && !data_rom_sel;
            was_read_q  <= !data_we;
        end else begin
            uart_sel_q  <= 1'b0;
            timer_sel_q <= 1'b0;
            spi_sel_q   <= 1'b0;
            trng_sel_q  <= 1'b0;
            ntt_sel_q   <= 1'b0;
            mlkem_sel_q <= 1'b0;
            ram_sel_q   <= 1'b0;
            rom_sel_q   <= 1'b0;
            unmapped_q  <= 1'b0;
            was_read_q  <= 1'b0;
        end
    end

    // Response one cycle after the request, or after SHA-3 took it
    logic data_req_q, sha3_rsp_q;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            data_req_q <= 1'b0;
            sha3_rsp_q <= 1'b0;
        end else begin
            data_req_q <= (data_gnt && !sha3_sel) || sha3_gnt;
            sha3_rsp_q <= sha3_gnt;
        end
    end

    always_comb begin
        data_rvalid = data_req_q;
        data_err    = unmapped_q;
        if (uart_sel_q && was_read_q)
            data_rdata = uart_rdata;
        else if (timer_sel_q && was_read_q)
            data_rdata = timer_rdata;
        else if (sha3_rsp_q)
            data_rdata = sha3_rdata;
        else if (trng_sel_q && was_read_q)
            data_rdata = trng_rdata;
        else if (ntt_sel_q && was_read_q)
            data_rdata = ntt_rdata;
        else if (ram_sel_q && was_read_q)
            data_rdata = ram_rdata;
        else if (rom_sel_q && was_read_q)
            data_rdata = rom_data_rdata;
        else if (spi_sel_q && was_read_q)
            data_rdata = 32'h0; // stub
        else
            data_rdata = 32'h0;
    end

    // Touch the ack signals so synth doesn't warn — they're not used in Phase 0
    // because we always rvalid one cycle after req.
    wire ack_unused = &{1'b0, uart_ack, timer_ack, ntt_ack};

    // ── LEDs ─────────────────────────────────────────────────────────────────
    // led[0]: heartbeat from timer IRQ (toggled in firmware via memory write)
    // led[1]: UART activity blink
    // led[2]: reserved
    // For Phase 0 hardware bring-up we drive a free-running heartbeat off the
    // 25 MHz clock so the board shows life even if firmware stalls.
    logic [23:0] heartbeat;
    always_ff @(posedge clk) begin
        if (!rst_n) heartbeat <= 24'd0;
        else        heartbeat <= heartbeat + 24'd1;
    end
    always_comb begin
        led[0] = heartbeat[23];     // ~1.5 Hz at 25 MHz
        led[1] = ~uart_tx;          // dim during idle (uart_tx idles high)
        led[2] = wdt_rst;           // pulse on watchdog timeout
    end

endmodule

`default_nettype wire
