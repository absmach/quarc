// Independent noise source and health monitor. No CPU-visible control or
// data register. Never poll for a new word while handing the previous one off.
`default_nettype none
`timescale 1ns/1ps
module kem_entropy (
    input wire clk, rst_n, ready,
    output wire valid, fail,
    output wire [31:0] word_out
);
    typedef enum logic [2:0] {Enable, Poll, Check, ReadWord, Deliver, Hold} state_t;
    state_t state;
`ifdef QUARC_ENTROPY_PROOF
    // Abstract the source so every possible response and alarm is covered.
    (* anyseq *) logic [31:0] data;
    (* anyseq *) logic alarm;
    assign fail = alarm;
`else
    wire noise_en, noise;
    wire [31:0] data;
    noise_source rings (.clk(clk), .en(noise_en), .noise(noise));
    trng source (
        .clk(clk), .rst_n(rst_n), .noise_en(noise_en), .noise(noise),
        .bus_req(state == Enable || (state == Poll && ready) || state == ReadWord),
        .bus_we(state == Enable),
        .bus_addr(state == Enable ? 8'h00 : state == Poll ? 8'h04 : 8'h08),
        .bus_wdata(32'd1), .bus_rdata(data), .irq_health(fail)
    );
`endif
    // A TRNG read is destructive and its registered response lasts one
    // cycle. Preserve it if the consumer stalls after requesting a word.
    logic [31:0] held_word;
    assign valid = rst_n && !fail && (state == Deliver || state == Hold);
    assign word_out = valid ? (state == Hold ? held_word : data) : 32'b0;
    always_ff @(posedge clk) begin
        if (!rst_n || fail || (valid && ready)) held_word <= '0;
        else if (state == Deliver) held_word <= data;
    end
    always_ff @(posedge clk) begin
        if (!rst_n) state <= Enable;
        else if (fail) state <= Poll;
        else case (state)
            Enable: state <= Poll;
            Poll: if (ready) state <= Check;
            Check: if (data[0]) state <= ReadWord; else state <= Poll;
            ReadWord: state <= Deliver;
            Deliver, Hold: if (ready) state <= Poll; else state <= Hold;
            default: state <= Poll;
        endcase
    end
`ifdef QUARC_ENTROPY_PROOF
    logic past_valid = 0;
    always @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!rst_n);
        if (!valid) assert(word_out == 0);
        if (fail || !rst_n) assert(!valid);
        if (past_valid) begin
            if ($past(!rst_n || fail || (valid && ready))) begin
                assert(!valid);
                assert(held_word == 0);
            end
            if (rst_n && !fail && $past(valid && !ready)) begin
                assert(valid);
                assert(word_out == $past(word_out));
            end
            if (state == Hold) assert($past(valid && !ready));
            cover(state == Hold && valid && ready && word_out != 0);
            cover(state == Hold && fail);
        end
    end
`endif
endmodule
`default_nettype wire
