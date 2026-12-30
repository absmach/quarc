// sha3_masked.sv - SHA-3 / SHAKE on the masked Keccak core
//
// Memory-mapped sponge (base 0x1000_0000). Firmware written for sha3.v works
// unchanged once the mask generator is seeded.
//   0x00 CTRL       WO  [2]=erase the state and stop; [0] and [1] are accepted
//                       and ignored (absorb and squeeze start by themselves)
//   0x04 STATUS     RO  [0]=ready [1]=[2]=output available [3]=error [4]=seeded
//   0x08 MODE       WO  0=SHA3-256 1=SHA3-512 2=SHAKE-128 3=SHAKE-256
//   0x0C DATA_IN    WO  next message word, LSB first (share 0)
//   0x10 DATA_OUT   RO  next output word, unmasked
//   0x14 LEN        WO  message bytes; starts a new message
//   0x18 SQUEEZE_LEN    ignored, any amount can be read
//   0x1C IRQ_EN     WO  [0]|[1] = interrupt when output is available
//   0x20 SHARE1_IN  WO  share 1 of the next DATA_IN word (default 0, one use)
//   0x24 SHARE0_OUT RO  share 0 of the next output word, does not advance
//   0x28 SHARE1_OUT RO  share 1 of the next output word, advances
//   0x30 RANDOM     RO  32 fresh bits from the mask generator, for masking in
//                       firmware; never the bits used inside the core
//   0x2C SEED       WO  five words seed the mask generator; stops any message
//
// There are no message or output buffers. bus_gnt stays low while the core is
// working, so the CPU waits on DATA_IN and DATA_OUT; STATUS never waits.
//
// Every absorbed word is remasked with fresh randomness, so a message written
// through DATA_IN alone is masked from the state onwards. It is still exposed on
// the bus: secrets that need protection there must use SHARE1_IN and the
// SHARE outputs. LEN without a seeded generator sets the error bit.

`default_nettype none
`timescale 1ns/1ps

module sha3_masked (
`ifdef QUARC_SE_HOST
    input wire scrub, scrub_we,
    input wire [5:0] scrub_addr,
    output wire scrub_bad,
`endif
    input  wire         clk,
    input  wire         rst_n,
    input  wire         bus_req,
    input  wire         bus_we,
    input  wire  [7:0]  bus_addr,
    input  wire  [31:0] bus_wdata,
    output logic        bus_gnt,
    output logic [31:0] bus_rdata,   // one cycle after the granted request
    output logic        irq_done
);
    typedef enum logic [2:0] {IDLE, CLEAR, ABSORB, PAD, PAD_END, PERM, SQUEEZE} state_e;
    state_e      st;
    logic [1:0]  mode_reg, mode;     // written value, value of this message
    logic [15:0] left;               // message bytes still to come
    logic [5:0]  idx;                // state word, 0..49
    logic        active;             // CLEAR continues into a message
    logic        final_block, error, irq_en;
    logic [31:0] share1;

    logic [5:0]  rate;
    logic [7:0]  pad;
    always_comb begin
        case (mode)
            2'd1:    rate = 6'd18;
            2'd2:    rate = 6'd42;
            default: rate = 6'd34;
        endcase
        pad = mode[1] ? 8'h1F : 8'h06;
    end

    // ── Bus ──────────────────────────────────────────────────────────────────
    logic rd_stat, rd_out, rd_s0, rd_s1, wr_in, acc, out_acc;
    logic rnd_valid, warming, rd_rnd;
    logic [63:0] rnd;
    assign rd_rnd  = !bus_we && (bus_addr == 8'h30);
    assign rd_stat = !bus_we && (bus_addr == 8'h04);
    assign rd_out  = !bus_we && (bus_addr == 8'h10);
    assign rd_s0   = !bus_we && (bus_addr == 8'h24);
    assign rd_s1   = !bus_we && (bus_addr == 8'h28);
    assign wr_in   = bus_we && (bus_addr == 8'h0C);

    logic stall;
    always_comb begin
        case (st)
            IDLE:    stall = warming;
            ABSORB:  stall = (left == 16'd0);
            SQUEEZE: stall = (rd_out || rd_s0 || rd_s1) && (idx == rate);
            default: stall = 1'b1;
        endcase
    end
    assign bus_gnt = bus_req && (rd_stat || !stall);
    assign acc     = bus_gnt && !rd_stat;
    assign out_acc = acc && (st == SQUEEZE);

    // A share register is only loaded when that share is asked for, so the two
    // meet in the XOR below for DATA_OUT reads only.
    logic [31:0] q0, q1, sr0, sr1;
    logic        stat_q;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            stat_q <= 1'b0;
            q0     <= '0;
            q1     <= '0;
        end else begin
            stat_q <= bus_req && rd_stat;
            q0     <= (acc && rd_rnd)                ? (rnd_valid ? rnd[31:0] : 32'h0) :
                      (out_acc && (rd_out || rd_s0)) ? sr0 : 32'h0;
            q1     <= (out_acc && (rd_out || rd_s1)) ? sr1 : 32'h0;
        end
    end
    assign bus_rdata = stat_q ? {27'b0, rnd_valid, error, {2{st == SQUEEZE}},
                                 (st == IDLE) || (st == SQUEEZE)}
                              : (q0 ^ q1);
    assign irq_done  = irq_en && (st == SQUEEZE);

    // ── State writes: message, padding, clearing ─────────────────────────────
    logic        s_we, take, partial;
    logic [5:0]  s_addr;
    logic [31:0] keep, padw, d0, d1;

    assign take    = (st == ABSORB) && acc && wr_in;
    assign partial = (left < 16'd4);
    always_comb begin
        keep = 32'hFFFF_FFFF;
        padw = 32'h0;
        if (partial)
            case (left[1:0])
                2'd1:    begin keep = 32'h0000_00FF; padw = {16'h0, pad, 8'h0}; end
                2'd2:    begin keep = 32'h0000_FFFF; padw = {8'h0, pad, 16'h0}; end
                default: begin keep = 32'h00FF_FFFF; padw = {pad, 24'h0}; end
            endcase
        d0     = 32'h0;
        d1     = 32'h0;
        s_we   = 1'b0;
        s_addr = idx;
        case (st)
            CLEAR: s_we = 1'b1;
            ABSORB: begin
                s_we = take;
                d0   = (bus_wdata & keep) ^ padw;
                d1   = share1 & keep;
            end
            PAD: begin
                s_we = 1'b1;
                d0   = {24'h0, pad};
            end
            PAD_END: begin
                s_we   = 1'b1;
                s_addr = rate - 6'd1;
                d0     = 32'h8000_0000;
            end
            default: ;
        endcase
    end

    // ── Control ──────────────────────────────────────────────────────────────
    logic start, core_busy, core_done, core_ready;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            st          <= IDLE;
            mode_reg    <= '0;
            mode        <= '0;
            left        <= '0;
            idx         <= '0;
            active      <= 1'b0;
            final_block <= 1'b0;
            error       <= 1'b0;
            irq_en      <= 1'b0;
            share1      <= '0;
            start       <= 1'b0;
        end else begin
            start <= 1'b0;
            case (st)
                CLEAR: begin
                    idx <= idx + 6'd1;
                    if (idx == 6'd49) begin
                        idx <= '0;
                        st  <= active ? ABSORB : IDLE;
                    end
                end
                ABSORB: begin
                    if (left == 16'd0) begin
                        st <= PAD;
                    end else if (take) begin
                        share1 <= '0;
                        left   <= partial ? 16'd0 : left - 16'd4;
                        idx    <= idx + 6'd1;
                        if (partial) begin
                            st <= PAD_END;
                        end else if (idx == rate - 6'd1) begin
                            st    <= PERM;
                            start <= 1'b1;
                        end
                    end
                end
                PAD: st <= PAD_END;
                PAD_END: begin
                    final_block <= 1'b1;
                    st          <= PERM;
                    start       <= 1'b1;
                end
                PERM: if (core_done) begin
                    idx <= '0;
                    st  <= final_block ? SQUEEZE : ABSORB;
                end
                SQUEEZE: begin
                    if (bus_req && stall) begin
                        st    <= PERM;
                        start <= 1'b1;
                    end else if (out_acc && (rd_out || rd_s1)) begin
                        idx <= idx + 6'd1;
                    end
                end
                default: ;
            endcase

            // Register writes; they are only granted while the core is idle
            if (acc && bus_we) begin
                case (bus_addr)
                    8'h00: if (bus_wdata[2]) begin
                        st     <= CLEAR;
                        idx    <= '0;
                        active <= 1'b0;
                        error  <= 1'b0;
                        share1 <= '0;
                    end
                    8'h08: mode_reg <= bus_wdata[1:0];
                    8'h14: begin
                        mode        <= mode_reg;
                        left        <= bus_wdata[15:0];
                        idx         <= '0;
                        share1      <= '0;
                        final_block <= 1'b0;
                        active      <= 1'b1;
                        error       <= !rnd_valid;
                        st          <= rnd_valid ? CLEAR : IDLE;
                    end
                    8'h1C: irq_en <= |bus_wdata[1:0];
                    8'h20: share1 <= bus_wdata;
                    8'h2C: st     <= IDLE;
                    default: ;
                endcase
            end
        end
    end

    mask_prng u_prng (
        .clk(clk), .rst_n(rst_n),
        .seed_we(acc && bus_we && (bus_addr == 8'h2C)), .seed(bus_wdata),
        .warming(warming), .valid(rnd_valid),
        .ready(core_ready || s_we || (acc && rd_rnd)), .rnd(rnd)
    );

`ifdef QUARC_SE_HOST
    // Compare each share independently, including equal nonzero shares.
    assign scrub_bad = core_busy || |sr0 || |sr1;
`else
    localparam bit scrub = 0, scrub_we = 0;
    localparam logic [5:0] scrub_addr = 0;
`endif
    keccak_masked u_core (
        .clk(clk), .rst_n(rst_n),
        .start(start), .busy(core_busy), .done(core_done),
        .s_we(scrub ? scrub_we : s_we), .s_xor(!scrub && st != CLEAR),
        .s_addr(scrub ? scrub_addr : s_addr),
        .s_wdata0(scrub ? 32'b0 : d0 ^ rnd[31:0]),
        .s_wdata1(scrub ? 32'b0 : d1 ^ rnd[31:0]),
        .s_rdata0(sr0), .s_rdata1(sr1),
        .rnd_valid(rnd_valid), .rnd_ready(core_ready), .rnd(rnd)
    );
endmodule

`default_nettype wire
