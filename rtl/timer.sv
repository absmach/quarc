// timer.sv - RISC-V machine-mode timer (mtime/mtimecmp) + watchdog
// Base address: 0x2000_0200
//
// Registers (8-bit local offset):
//   0x00  MTIME_LO     RW  mtime[31:0]
//   0x04  MTIME_HI     RW  mtime[63:32]
//   0x08  MTIMECMP_LO  RW  mtimecmp[31:0]
//   0x0C  MTIMECMP_HI  RW  mtimecmp[63:32]
//   0x10  WDT_LOAD     WO  write any value to restart the watchdog
//   0x14  WDT_CTRL     WO  [0]=enable watchdog, stays on until reset
//   0x18  WDT_PERIOD   WO  watchdog timeout in clock cycles, ignored once
//                          enabled. default: 100 ms
//
// timer_irq asserts whenever mtime >= mtimecmp.
// wdt_rst pulses high for one cycle on watchdog timeout. The top level then
// resets the processor and bus. Runaway code cannot stop the watchdog, slow
// it down or hold it off with writes to other registers.

`default_nettype none
`timescale 1ns/1ps

module timer #(
    parameter int CLK_FREQ        = 15_000_000,
    parameter int WDT_DEFAULT     = CLK_FREQ / 10  // 100 ms
) (
    input  wire         clk,
    input  wire         rst_n,

    // Bus
    input  wire         bus_req,
    input  wire         bus_we,
    input  wire  [7:0]  bus_addr,
    input  wire  [31:0] bus_wdata,
    output logic [31:0] bus_rdata,
    output logic        bus_ack,

    // Outputs
    output logic        timer_irq,
    output logic        wdt_rst
);

    // ── mtime / mtimecmp ─────────────────────────────────────────────────────
    logic [63:0] mtime;
    logic [63:0] mtimecmp;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            mtime    <= 64'd0;
            mtimecmp <= 64'hFFFF_FFFF_FFFF_FFFF;
        end else begin
            // Free-running counter
            mtime <= mtime + 64'd1;

            if (bus_req && bus_we) begin
                case (bus_addr[7:0])
                    8'h00: mtime[31:0]     <= bus_wdata;
                    8'h04: mtime[63:32]    <= bus_wdata;
                    8'h08: mtimecmp[31:0]  <= bus_wdata;
                    8'h0C: mtimecmp[63:32] <= bus_wdata;
                    default: ;
                endcase
            end
        end
    end

    assign timer_irq = (mtime >= mtimecmp);

    // ── Watchdog ─────────────────────────────────────────────────────────────
    logic [31:0] wdt_period;
    logic [31:0] wdt_count;
    logic        wdt_enable;
    wire         kick = bus_req && bus_we && bus_addr == 8'h10;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wdt_period <= WDT_DEFAULT[31:0];
            wdt_count  <= WDT_DEFAULT[31:0];
            wdt_enable <= 1'b0;
            wdt_rst    <= 1'b0;
        end else begin
            wdt_rst <= 1'b0;
            if (wdt_enable) begin
                if (kick) wdt_count <= wdt_period;
                else if (wdt_count == 32'd0) begin
                    wdt_rst   <= 1'b1;
                    wdt_count <= wdt_period;
                end else wdt_count <= wdt_count - 32'd1;
            end else if (bus_req && bus_we && bus_addr == 8'h14) begin
                wdt_enable <= bus_wdata[0];
                wdt_count  <= wdt_period;
            end else if (bus_req && bus_we && bus_addr == 8'h18)
                wdt_period <= bus_wdata;
        end
    end

    // ── Bus read mux ─────────────────────────────────────────────────────────
    // The response comes one cycle after the request, when the master may
    // already drive another address, so decode reads from a registered copy.
    logic [7:0] raddr_q;
    always_ff @(posedge clk) begin
        if (!rst_n)       raddr_q <= 8'h0;
        else if (bus_req) raddr_q <= bus_addr;
    end

    always_comb begin
        bus_ack   = bus_req;
        bus_rdata = 32'h0;
        case (raddr_q)
            8'h00: bus_rdata = mtime[31:0];
            8'h04: bus_rdata = mtime[63:32];
            8'h08: bus_rdata = mtimecmp[31:0];
            8'h0C: bus_rdata = mtimecmp[63:32];
            default: bus_rdata = 32'h0;
        endcase
    end

endmodule

`default_nettype wire
