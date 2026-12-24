// sha3.v - SHA-3 / SHAKE wrapper around keccak_f1600
//
// Memory-mapped sponge (base 0x1000_0000):
//   0x00 CTRL          WO  [0]=absorb_start [1]=squeeze_start [2]=soft_reset
//   0x04 STATUS        RO  [0]=ready [1]=absorb_done [2]=squeeze_done [3]=error
//   0x08 MODE          WO  [2:0] 0=SHA3-256 1=SHA3-512 2=SHAKE-128 3=SHAKE-256
//   0x0C DATA_IN       WO  32-bit absorb word (byte buffer, LSB first)
//   0x10 DATA_OUT      RO  32-bit squeeze word (LSB first, auto-advance)
//   0x14 LEN           WO  absorb byte count
//   0x18 SQUEEZE_LEN   WO  number of output bytes requested
//   0x1C IRQ_EN        WO  [0]=absorb_done_irq [1]=squeeze_done_irq
//
// Flow: set MODE, write LEN and the message via DATA_IN, pulse CTRL[0].
// Absorb pads (SHA3 0x06 / SHAKE 0x1F, then 0x80) and permutes. When
// STATUS[1] sets, write SQUEEZE_LEN, pulse CTRL[1], then read DATA_OUT.

`default_nettype none
`timescale 1ns/1ps

module sha3 #(
    parameter integer OUT_MAX = 256,          // output buffer bytes (>= max squeeze_len)
    parameter integer MSG_MAX = 512           // message buffer bytes (>= max absorb len)
) (
    input  wire        clk,
    input  wire        rst_n,
    // Bus interface (base 0x1000_0000)
    input  wire        bus_req,
    input  wire        bus_we,
    input  wire [7:0]  bus_addr,
    input  wire [31:0] bus_wdata,
    output reg  [31:0] bus_rdata,
    output reg         bus_ack,
    // Interrupt
    output wire        irq_done,
    // Shared Keccak engine (client 0)
    output reg             perm_req,
    output wire [1599:0]   perm_state_in,
    input  wire            perm_done,
    input  wire [1599:0]   perm_state_out
);

    // ------------------------------------------------------------------
    // Constants
    // ------------------------------------------------------------------
    localparam [2:0] IDLE    = 3'd0;
    localparam [2:0] ABSORB  = 3'd1;
    localparam [2:0] REQ     = 3'd2;
    localparam [2:0] PERMUTE = 3'd3;
    localparam [2:0] SQUEEZE = 3'd4;

    localparam [5:0] LAST_WORD = 6'd49;       // 1600 bits = 50 words

    // ------------------------------------------------------------------
    // Registers / signals
    // ------------------------------------------------------------------
    reg [2:0]   fsm;
    reg [1:0]   mode;
    reg [11:0]  len;
    reg [11:0]  squeeze_len;
    reg [1:0]   irq_en;

    reg [11:0]  out_pos;        // squeeze write pointer (bytes)
    reg [11:0]  msg_wr;         // DATA_IN buffer write pointer (bytes)
    reg [11:0]  out_rd;         // DATA_OUT buffer read pointer (bytes)

    // The state rotates by one 32-bit word per cycle, so absorb and squeeze
    // only touch word 0. A full turn is 50 cycles for every rate, after which
    // the state is aligned again for the permutation.
    reg [1599:0] state;
    assign perm_state_in = state;   // held stable until perm_done

    // absorb pipeline: 0 = read buffer, 1 = pad, 2 = XOR into state
    reg [5:0]   idx;            // word index in the current turn
    reg         issue;          // stage 0 active
    reg [9:0]   msg_rd;         // buffer read pointer (words)
    reg         s1_valid, s1_in_rate, s1_rate_end, s1_end;
    reg         s2_valid, s2_end;
    reg [31:0]  s2_word;
    reg [11:0]  msg_left;       // message bytes not yet absorbed
    reg         pad_done;       // domain/pad byte already absorbed
    reg         final_block;
    reg         squeezing;      // PERMUTE returns to SQUEEZE, not ABSORB
    reg [10:0]  out_left;       // output words still to write

    // Message and output buffers: word-addressed, synchronous-read RAMs
    reg [31:0]  msg_mem [0:MSG_MAX/4 - 1];
    reg [31:0]  out_mem [0:OUT_MAX/4 - 1];   // output buffer
    reg [31:0]  msg_wrd_q;                   // pre-read absorb word
    reg [31:0]  out_wrd_q;                   // registered DATA_OUT word

    reg         ready, absorb_done, squeeze_done, error;

    // one-cycle command pulses from CTRL writes
    reg         absorb_start_req;
    reg         squeeze_start_req;
    reg         soft_reset;

    // delayed DATA_OUT read request: the bus returns rdata one cycle after
    // the request, so the buffer pointer must advance one cycle later too,
    // otherwise the read would skip to the next word.
    reg         read_data_out_q;

    // ------------------------------------------------------------------
    // Rate in 32-bit words and domain-separation pad byte
    // ------------------------------------------------------------------
    wire [5:0] rate_w = (mode == 2'd1) ? 6'd18 :     // SHA3-512
                        (mode == 2'd2) ? 6'd42 :     // SHAKE-128
                                         6'd34;      // SHA3-256 / SHAKE-256
    wire [7:0] pad    = mode[1] ? 8'h1F : 8'h06;     // SHAKE vs SHA3

    // Message word with the pad byte placed right after the last message byte
    wire        full_word = (msg_left >= 12'd4);
    reg  [31:0] msg_word;
    always @(*) begin
        if (pad_done)
            msg_word = 32'h0;
        else if (full_word)
            msg_word = msg_wrd_q;
        else
            case (msg_left[1:0])
                2'd0:    msg_word = {24'h0, pad};
                2'd1:    msg_word = {16'h0, pad, msg_wrd_q[7:0]};
                2'd2:    msg_word = {8'h0, pad, msg_wrd_q[15:0]};
                default: msg_word = {pad, msg_wrd_q[23:0]};
            endcase
    end
    wire last_block = pad_done || !full_word;        // valid on the last rate word

    // ------------------------------------------------------------------
    // Shared Keccak engine: permutation is requested via perm_req and the
    // result arrives on perm_done / perm_state_out (client 0).
    // ------------------------------------------------------------------

    // ------------------------------------------------------------------
    // Bus interface
    // ------------------------------------------------------------------
    // The response comes one cycle after the request, when the master may
    // already drive another address, so decode reads from a registered copy.
    reg [7:0] raddr_q;
    always @(posedge clk) begin
        if (!rst_n)       raddr_q <= 8'h0;
        else if (bus_req) raddr_q <= bus_addr;
    end

    always @(*) begin
        bus_rdata = 32'h0;
        case (raddr_q)
            8'h04: bus_rdata = {28'b0, error, squeeze_done, absorb_done, ready};
            8'h10: bus_rdata = out_wrd_q;
            default: bus_rdata = 32'h0;
        endcase
    end

    always @(*) begin
        bus_ack = bus_req;
    end

    // ------------------------------------------------------------------
    // Core FSM
    // ------------------------------------------------------------------
    always @(posedge clk) begin
        if (!rst_n) begin
            fsm             <= IDLE;
            mode            <= 2'd0;
            len             <= 12'd0;
            squeeze_len     <= 12'd0;
            irq_en          <= 2'd0;
            issue <= 1'b0;
            s1_valid <= 1'b0;
            s2_valid <= 1'b0;
            idx <= 6'd0;
            msg_rd <= 10'd0;
            msg_left <= 12'd0;
            out_left <= 11'd0;
            pad_done <= 1'b0;
            final_block <= 1'b0;
            squeezing <= 1'b0;
            s1_in_rate <= 1'b0;
            s1_rate_end <= 1'b0;
            s1_end <= 1'b0;
            s2_end <= 1'b0;
            s2_word <= 32'h0;
            read_data_out_q <= 1'b0;
            out_pos         <= 12'd0;
            msg_wr          <= 12'd0;
            out_rd          <= 12'd0;
            state           <= 1600'b0;
            perm_req        <= 1'b0;
            ready           <= 1'b1;
            absorb_done     <= 1'b0;
            squeeze_done    <= 1'b0;
            error           <= 1'b0;
            absorb_start_req<= 1'b0;
            squeeze_start_req<= 1'b0;
            soft_reset      <= 1'b0;
        end else begin
            // default: pulses clear
            absorb_start_req  <= 1'b0;
            squeeze_start_req <= 1'b0;
            soft_reset        <= 1'b0;

            // latch the DATA_OUT read request; advance out_rd one cycle later
            read_data_out_q <= bus_req && !bus_we && (bus_addr == 8'h10);
            if (read_data_out_q)
                out_rd <= out_rd + 4;

            // synchronous DATA_OUT read (RAM): capture the word on request,
            // serve it on the bus's rvalid cycle.
            if (bus_req && !bus_we && bus_addr == 8'h10)
                out_wrd_q <= out_mem[out_rd[9:2]];

            msg_wrd_q <= msg_mem[msg_rd];

            // ---- bus writes ----
            if (bus_req && bus_we) begin
                case (bus_addr[7:0])
                    8'h00: begin
                        if (bus_wdata[0]) absorb_start_req   <= 1'b1;
                        if (bus_wdata[1]) squeeze_start_req  <= 1'b1;
                        if (bus_wdata[2]) soft_reset         <= 1'b1;
                    end
                    8'h08: mode        <= bus_wdata[2:0];
                    8'h0C: begin
                        msg_mem[msg_wr[11:2]] <= bus_wdata;
                        msg_wr                <= msg_wr + 4;
                    end
                    8'h14: len         <= bus_wdata[11:0];
                    8'h18: squeeze_len <= bus_wdata[11:0];
                    8'h1C: irq_en      <= bus_wdata[1:0];
                    default: ;
                endcase
            end

            if (soft_reset) begin
                fsm           <= IDLE;
                issue <= 1'b0;
                s1_valid <= 1'b0;
                s2_valid <= 1'b0;
                idx <= 6'd0;
                msg_rd <= 10'd0;
                msg_left <= 12'd0;
                out_left <= 11'd0;
                pad_done <= 1'b0;
                final_block <= 1'b0;
                squeezing <= 1'b0;
                out_pos       <= 10'd0;
                msg_wr        <= 12'd0;
                out_rd        <= 10'd0;
                state         <= 1600'b0;
                perm_req <= 1'b0;
                ready         <= 1'b1;
                absorb_done   <= 1'b0;
                squeeze_done  <= 1'b0;
                error         <= 1'b0;
            end else begin
                case (fsm)
                    IDLE: begin
                        ready <= 1'b1;
                        if (absorb_start_req) begin
                            ready       <= 1'b0;
                            msg_wr      <= 12'd0;
                            out_rd      <= 10'd0;
                            idx         <= 6'd0;
                            issue       <= 1'b1;
                            msg_rd      <= 10'd0;
                            msg_left    <= len;
                            pad_done    <= 1'b0;
                            final_block <= 1'b0;
                            squeezing   <= 1'b0;
                            state       <= 1600'b0;
                            absorb_done <= 1'b0;
                            squeeze_done<= 1'b0;
                            error       <= 1'b0;
                            fsm         <= ABSORB;
                        end else if (squeeze_start_req) begin
                            if (!absorb_done) begin
                                error <= 1'b1;
                            end else begin
                                ready         <= 1'b0;
                                out_pos       <= 10'd0;
                                out_rd        <= 10'd0;
                                squeeze_done  <= 1'b0;
                                error         <= 1'b0;
                                idx           <= 6'd0;
                                squeezing     <= 1'b1;
                                out_left      <= {1'b0, squeeze_len[11:2]} + {10'd0, |squeeze_len[1:0]};
                                fsm           <= SQUEEZE;
                            end
                        end
                    end

                    ABSORB: begin
                        // stage 0: read the buffer for the rate words
                        s1_valid    <= issue;
                        s1_in_rate  <= (idx < rate_w);
                        s1_rate_end <= (idx == rate_w - 6'd1);
                        s1_end      <= (idx == LAST_WORD);
                        if (issue) begin
                            idx <= idx + 6'd1;
                            if (idx < rate_w) msg_rd <= msg_rd + 10'd1;
                            if (idx == LAST_WORD) issue <= 1'b0;
                        end

                        // stage 1: pad; 0x80 closes the final block
                        s2_valid <= s1_valid;
                        s2_end   <= s1_end;
                        s2_word  <= 32'h0;
                        if (s1_valid && s1_in_rate) begin
                            s2_word <= msg_word | {s1_rate_end && last_block, 31'h0};
                            if (full_word) msg_left <= msg_left - 12'd4;
                            else           pad_done <= 1'b1;
                            if (s1_rate_end) final_block <= last_block;
                        end

                        // stage 2: XOR into word 0 and rotate
                        if (s2_valid) begin
                            state <= {state[31:0] ^ s2_word, state[1599:32]};
                            if (s2_end) fsm <= REQ;
                        end
                    end

                    REQ: begin
                        perm_req <= 1'b1;
                        fsm      <= PERMUTE;
                    end

                    PERMUTE: begin
                        perm_req <= 1'b0;
                        if (perm_done) begin
                            state <= perm_state_out;
                            idx   <= 6'd0;
                            if (squeezing) begin
                                fsm <= SQUEEZE;
                            end else if (final_block) begin
                                absorb_done <= 1'b1;
                                fsm         <= IDLE;
                            end else begin
                                issue <= 1'b1;
                                fsm   <= ABSORB;
                            end
                        end
                    end

                    SQUEEZE: begin
                        state <= {state[31:0], state[1599:32]};
                        idx   <= idx + 6'd1;
                        if (idx < rate_w && out_left != 11'd0) begin
                            out_mem[out_pos[9:2]] <= state[31:0];
                            out_pos  <= out_pos + 12'd4;
                            out_left <= out_left - 11'd1;
                        end
                        if (idx == LAST_WORD) begin
                            if (out_left != 11'd0) begin
                                fsm <= REQ;
                            end else begin
                                squeeze_done <= 1'b1;
                                fsm          <= IDLE;
                            end
                        end
                    end

                    default: fsm <= IDLE;
                endcase
            end
        end
    end

    assign irq_done = (irq_en[0] & absorb_done) | (irq_en[1] & squeeze_done);

endmodule

`default_nettype wire
