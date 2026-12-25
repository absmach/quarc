// Private word-stream interface to masked Keccak. Input includes the domain
// suffix in the first unused byte. The sponge adds the last bit of pad10*1.
`default_nettype none
`timescale 1ns/1ps
module kem_sponge (
    input wire clk, rst_n, start, wipe,
    input wire [5:0] rate, // words
    input wire [63:0] din, rnd,
    input wire push, last, pop,
    output wire ready, valid, clean,
    output wire [63:0] dout
);
    typedef enum logic [3:0] {Idle, Clear, Absorb, Pad, Launch, WaitPerm, Squeeze, Exhausted, Erase} state_t;
    state_t state;
    logic [5:0] pos;
    logic final_block;
    wire perm_done;
    wire clear = state == Clear || state == Erase;
    wire write = clear || state == Pad || (ready && push);
    wire [31:0] mask = state == Erase ? 0 : rnd[31:0];
    wire [63:0] word_in = clear ? 0 : state == Pad ? 64'h80000000 : din;
    assign ready = state == Absorb;
    assign valid = state == Squeeze;
    assign clean = state == Idle;

    keccak_masked perm (
        .clk(clk), .rst_n(rst_n && !wipe), .start(state == Launch),
        .busy(), .done(perm_done), .s_we(write), .s_xor(!clear),
        .s_addr(state == Pad ? rate - 6'd1 : pos),
        .s_wdata0(word_in[31:0] ^ mask), .s_wdata1(word_in[63:32] ^ mask),
        .s_rdata0(dout[31:0]), .s_rdata1(dout[63:32]),
        .rnd_valid(1'b1), .rnd_ready(), .rnd(rnd)
    );
    always_ff @(posedge clk) begin
        if (!rst_n || wipe) begin
            state <= Erase;
            pos <= 0;
            final_block <= 0;
        end else if (start) begin
            state <= Clear;
            pos <= 0;
            final_block <= 0;
        end else case (state)
            Clear, Erase: begin
                pos <= pos + 1'b1;
                if (pos == 49) begin
                    pos <= 0;
                    if (state == Clear) state <= Absorb;
                    else state <= Idle;
                end
            end
            Absorb: if (push) begin
                if (last) state <= Pad;
                else if (pos == rate-1) state <= Launch;
                else pos <= pos + 1'b1;
            end
            Pad: begin
                final_block <= 1;
                state <= Launch;
            end
            Launch: state <= WaitPerm;
            WaitPerm: if (perm_done) begin
                pos <= 0;
                if (final_block) state <= Squeeze;
                else state <= Absorb;
            end
            Squeeze: if (pop) begin
                if (pos == rate-1) state <= Exhausted;
                else pos <= pos + 1'b1;
            end
            // The final sample may consume exactly the last word of a block.
            // Launching speculatively would collide with the next Clear.
            Exhausted: if (pop) state <= Launch;
            default: state <= Idle;
        endcase
    end
endmodule
`default_nettype wire
