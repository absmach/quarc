// SPDX-License-Identifier: CERN-OHL-P-2.0
// Private seed acquisition and HMAC_DRBG. This is an evaluation profile.
// One SHA-256 digest per 32 fresh raw words. Startup uses another independent
// batch for the nonce. Raw bits and seed state have no software interface.
`default_nettype none
`timescale 1ns/1ps
module quarc_random #(
    parameter int unsigned ReseedInterval = 1024
) (
    input wire clk, rst_n, raw_valid, raw_fail,
    input wire [31:0] raw_word,
    output wire raw_ready,
    input wire ready,
    output wire valid, fail,
    output wire [31:0] word_out
);
    typedef enum logic [2:0] {Collect, Launch, WaitHash, Submit, Run} phase_t;
    phase_t phase;
    logic [511:0] samples;
    logic [3:0] index;
    logic [1:0] part;
    logic nonce, fault;
    logic [383:0] material;
    wire need_seed, instantiated, gen_start, gen_first, done;
    wire [511:0] gen_block;
    wire [255:0] digest;
    assign fail = raw_fail || fault;
    wire live = rst_n && !fail;
    assign raw_ready = live && phase == Collect;
    wire generator = phase == Run;
    wire [511:0] seed_block = part == 2 ? {1'b1,447'b0,64'd1024} : samples;
    quarc_sha256_block hash (
        .clk(clk), .rst_n(live), .start(generator ? gen_start : phase == Launch),
        .first(generator ? gen_first : part == 0),
        .block_in(generator ? gen_block : seed_block), .done(done), .digest(digest)
    );
    quarc_hmac_drbg #(.ReseedInterval(ReseedInterval)) drbg (
        .clk(clk), .rst_n(live), .seed_valid(phase == Submit), .seed(material),
        .need_seed(need_seed), .instantiated(instantiated),
        .ready(ready), .valid(valid), .word_out(word_out),
        .start(gen_start), .first(gen_first), .block_out(gen_block),
        .done(done && generator), .digest(digest)
    );

    always_ff @(posedge clk) begin
        if (!rst_n) fault <= 0;
        else if (raw_fail) fault <= 1;
        if (!live) begin
            phase <= Collect;
            samples <= 0;
            material <= 0;
            index <= 0;
            part <= 0;
            nonce <= 0;
        end else case (phase)
            Collect: if (raw_valid) begin
                samples <= {samples[479:0],raw_word};
                index <= index + 1'b1;
                if (&index) phase <= Launch;
            end
            Launch: begin
                samples <= 0;
                phase <= WaitHash;
            end
            WaitHash: if (done) begin
                if (part != 2) begin
                    part <= part + 1'b1;
                    if (part == 0) phase <= Collect; else phase <= Launch;
                end else begin
                    part <= 0;
                    if (nonce) material[127:0] <= digest[255:128];
                    else material[383:128] <= digest;
                    if (!instantiated && !nonce) begin
                        nonce <= 1;
                        phase <= Collect;
                    end else begin
                        nonce <= 0;
                        phase <= Submit;
                    end
                end
            end
            Submit: begin
                material <= 0;
                phase <= Run;
            end
            Run: if (need_seed) phase <= Collect;
            default: fault <= 1;
        endcase
    end
endmodule
`default_nettype wire
