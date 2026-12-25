// Independent noise source and health monitor. No CPU-visible control or
// data register. Never poll for a new word while handing the previous one off.
`default_nettype none
`timescale 1ns/1ps
module kem_entropy (
    input wire clk, rst_n, ready,
    output wire valid, fail,
    output wire [31:0] word_out
);
    typedef enum logic [2:0] {Enable, Poll, Check, ReadWord, Deliver} state_t;
    state_t state;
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
    assign valid = state == Deliver && !fail;
    assign word_out = data;
    always_ff @(posedge clk) begin
        if (!rst_n) state <= Enable;
        else case (state)
            Enable: state <= Poll;
            Poll: if (ready) state <= Check;
            Check: if (data[0]) state <= ReadWord; else state <= Poll;
            ReadWord: state <= Deliver;
            default: state <= Poll;
        endcase
    end
endmodule
`default_nettype wire
