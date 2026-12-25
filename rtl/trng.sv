// trng.sv - collects bits from a noise source and tests them (SP 800-90B)
//
// MMIO (base 0x1000_0500):
//   0x00 CTRL        WO  [0]=enable (0 stops the source and drops all bits)
//   0x04 STATUS      RO  [0]=word ready [1]=health_fail [2]=rct_fail
//                        [3]=apt_fail [4]=startup test passed
//   0x08 RANDOM      RO  32 new raw bits, 0 if none are ready; each bit is
//                        handed out once
//
// The noise is sampled every SAMPLE_DIV cycles. The first STARTUP samples are
// only tested, never output. A failed test stops output until reset.
//
// Test limits assume at least 0.5 bit of min-entropy per sample and a false
// alarm rate of 2^-30 (SP 800-90B, 4.4.1 and 4.4.2).
//
// The words are raw noise, not full-entropy random numbers. They may seed the
// mask generator; keys and nonces need them conditioned through the DRBG.

`default_nettype none
`timescale 1ns/1ps

module trng #(
    parameter int SAMPLE_DIV = 64,
    parameter int STARTUP    = 1024
) (
    input  wire         clk,
    input  wire         rst_n,

    output logic        noise_en,
    input  wire         noise,       // asynchronous

    input  wire         bus_req,
    input  wire         bus_we,
    input  wire  [7:0]  bus_addr,
    input  wire  [31:0] bus_wdata,
    output logic [31:0] bus_rdata,   // one cycle after the request
    output logic        irq_health
);
    localparam logic [5:0]  RCT_CUTOFF = 6'd61;    // 1 + 30 / 0.5
    localparam logic [9:0]  APT_CUTOFF = 10'd810;  // of a window of 1,024

    logic enable, rct_fail, apt_fail, health_fail;
    assign health_fail = rct_fail || apt_fail;
    assign irq_health  = health_fail;
    assign noise_en    = enable && !health_fail;

    // ── Sampling ─────────────────────────────────────────────────────────────
    logic [1:0]  sync;
    logic [15:0] div;
    logic        tick, sample;
    assign tick   = noise_en && (div == 16'd0);
    assign sample = sync[1];
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sync <= '0;
            div  <= '0;
        end else begin
            sync <= {sync[0], noise};
            if (!noise_en || div == 16'd0) div <= 16'(SAMPLE_DIV - 1);
            else                           div <= div - 16'd1;
        end
    end

    // ── Health tests ─────────────────────────────────────────────────────────
    logic        prev, apt_ref;
    logic [5:0]  run;                // length of the current run, 0 = no sample yet
    logic [9:0]  apt_pos, apt_cnt, apt_next;
    logic [15:0] startup;            // samples still to test before output
    assign apt_next = apt_cnt + 10'(sample == apt_ref);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            prev     <= 1'b0;
            run      <= '0;
            rct_fail <= 1'b0;
            apt_fail <= 1'b0;
            apt_ref  <= 1'b0;
            apt_pos  <= '0;
            apt_cnt  <= '0;
            startup  <= 16'(STARTUP);
        end else if (!enable) begin
            run      <= '0;
            apt_pos  <= '0;
            startup  <= 16'(STARTUP);
        end else if (tick) begin
            prev <= sample;
            if (run != 6'd0 && sample == prev) begin
                run <= run + 6'd1;
                if (run + 6'd1 >= RCT_CUTOFF) rct_fail <= 1'b1;
            end else begin
                run <= 6'd1;
            end

            apt_pos <= apt_pos + 10'd1;      // wraps after 1,024
            if (apt_pos == 10'd0) begin
                apt_ref <= sample;
                apt_cnt <= 10'd1;
            end else begin
                apt_cnt <= apt_next;
                if (apt_next >= APT_CUTOFF) apt_fail <= 1'b1;
            end

            if (startup != 16'd0) startup <= startup - 16'd1;
        end
    end

    // ── Words ────────────────────────────────────────────────────────────────
    // A full word waits in `shift` until it is read; samples taken meanwhile
    // are tested and dropped.
    logic [31:0] shift;
    logic [5:0]  bits;
    logic        ready, take;
    assign ready = bits[5] && noise_en;
    assign take  = bus_req && !bus_we && (bus_addr == 8'h08) && ready;

    always_ff @(posedge clk) begin
        if (!rst_n || !noise_en) begin
            shift <= '0;
            bits  <= '0;
        end else if (take) begin
            shift <= '0;
            bits  <= '0;
        end else if (tick && startup == 16'd0 && !bits[5]) begin
            shift <= {shift[30:0], sample};
            bits  <= bits + 6'd1;
        end
    end

    // ── Bus ──────────────────────────────────────────────────────────────────
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            enable    <= 1'b0;
            bus_rdata <= '0;
        end else begin
            if (bus_req && bus_we && bus_addr == 8'h00) enable <= bus_wdata[0];
            bus_rdata <= '0;
            if (take)
                bus_rdata <= shift;
            else if (bus_req && !bus_we && bus_addr == 8'h04)
                bus_rdata <= {27'b0, enable && startup == 16'd0, apt_fail, rct_fail, health_fail, ready};
        end
    end

`ifdef FORMAL
    // Proven for every noise sequence and every bus access
    logic       past;
    logic [7:0] same;                // run length counted independently
    logic       f_prev, f_fail;
    initial past = 1'b0;
    always_ff @(posedge clk) begin
        past <= 1'b1;
        if (!past) assume (!rst_n); else assume (rst_n);
        f_fail <= rst_n && health_fail;
        if (!rst_n || !enable) same <= '0;
        else if (tick) begin
            f_prev <= sample;
            same   <= (same != 0 && sample == f_prev) ? same + 8'd1 : 8'd1;
        end
        if (past && rst_n) begin
            if (f_fail) assert (health_fail);              // latched
            if (same >= 8'd61) assert (rct_fail);          // stuck source caught
            if (rct_fail && !f_fail) assert (same >= 8'd61);
            if (health_fail) assert (!ready && !noise_en); // no output after it
            if (ready) assert (startup == 0);              // none before the test
        end
    end
`endif
endmodule

`default_nettype wire
