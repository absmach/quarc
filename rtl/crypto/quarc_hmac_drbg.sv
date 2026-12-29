// SPDX-License-Identifier: CERN-OHL-P-2.0
// SP 800-90A Rev.1 section 10.1.2. Fixed 1024-bit requests, SHA-256,
// no personalization, additional input or prediction resistance.
// Shares a single private SHA-256 block engine with the seed collector.
`default_nettype none
`timescale 1ns/1ps
module quarc_hmac_drbg #(
    parameter int unsigned ReseedInterval = 1024
) (
    input wire clk, rst_n,
    output wire need_seed, instantiated,
    input wire seed_valid,
    input wire [383:0] seed, // entropy || nonce, or entropy || 128'b0 on reseed
    input wire ready,
    output wire valid,
    output wire [31:0] word_out,
    output wire start, first, load,
    output logic [31:0] block_out,
    input wire done,
    input wire [255:0] digest
);
    typedef enum logic [2:0] {Idle, Fill, Launch, WaitHash, Store, Deliver} state_t;
    typedef enum logic [2:0] {Key0, Value0, Key1, Value1, Generate} op_t;
    typedef enum logic [2:0] {IPad, Message, Tail, OPad, Outer} part_t;
    state_t state;
    op_t op;
    part_t part;
    logic [255:0] key, value, inner;
    logic [383:0] material;
    logic [1023:0] result;
    logic [1:0] chunk;
    logic [4:0] index;
    logic initialized, seeding;
    localparam int Width = $clog2(ReseedInterval+1);
    logic [Width-1:0] requests;
    wire key_step = op == Key0 || op == Key1;
    wire [7:0] separator = op == Key1 ? 8'h01 : 8'h00;
    assign instantiated = initialized;
    assign need_seed = state == Idle && (!initialized || requests >= Width'(ReseedInterval));
    assign valid = rst_n && state == Deliver;
    assign word_out = valid ? result[1023:992] : 0;
    assign start = state == Launch;
    assign first = part == IPad || part == OPad;

    // Build the HMAC prefix, payload and padding one word at a time.
    // Seeded key updates use the first 31 bytes here and the rest in Tail.
    logic [3:0] pos;
    wire [2:0] lane = pos[2:0];
    wire [255:0] seed_prefix = {separator,material[383:136]};
    wire [159:0] seed_tail = initialized ?
        {material[135:128],8'h80,144'b0} : {material[135:0],8'h80,16'b0};
    assign load = state == Fill;
    always @* begin
        block_out = 0;
        case (part)
            IPad, OPad: block_out = (pos[3] ? 32'b0 : key[255-32*lane-:32]) ^
                                   (part == IPad ? 32'h36363636 : 32'h5c5c5c5c);
            Message, Outer: begin
                if (!pos[3])
                    block_out = part == Outer ? inner[255-32*lane-:32] : value[255-32*lane-:32];
                else if (part == Message && key_step && seeding)
                    block_out = seed_prefix[255-32*lane-:32];
                else if (pos == 8)
                    block_out = part == Message && key_step ? {separator,8'h80,16'b0} : 32'h80000000;
                else if (&pos)
                    block_out = part == Message && key_step ? 776 : 768;
            end
            Tail: begin
                if (pos < 5) block_out = seed_tail[159-32*lane-:32];
                else if (&pos) block_out = initialized ? 1032 : 1160;
            end
            default: ;
        endcase
    end

    wire hash_complete = state == WaitHash && done;
    wire outer_complete = hash_complete && part == Outer;
    always_ff @(posedge clk) begin
        if (!rst_n || (outer_complete && op == Value1)) material <= 0;
        else if (state == Idle && seed_valid) material <= seed;
        if (!rst_n || outer_complete) inner <= 0;
        else if (hash_complete && (part == Tail ||
                 (part == Message && !(key_step && seeding)))) inner <= digest;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= Idle;
            pos <= 0;
            op <= Key0;
            part <= IPad;
            initialized <= 0;
            seeding <= 0;
            requests <= 0;
            key <= 0;
            value <= {32{8'h01}};
            result <= 0;
            chunk <= 0;
            index <= 0;
        end else begin
            // Reset already wins above. Keep its policy and alarm inputs
            // off the 1024-bit shift enable while gating valid immediately.
            if (state == Store || (state == Deliver && ready))
                result <= {result[991:0], state == Store ?
                           digest[255-32*index[2:0]-:32] : 32'b0};
            case (state)
                Idle: if (seed_valid) begin
                    seeding <= 1;
                    op <= Key0;
                    state <= Fill;
                end else if (ready && !need_seed) begin
                    chunk <= 0;
                    op <= Generate;
                    state <= Fill;
                end
                Fill: begin
                    pos <= pos + 1'b1;
                    if (&pos) state <= Launch;
                end
                Launch: state <= WaitHash;
                WaitHash: if (done) begin
                    state <= Fill;
                    case (part)
                        IPad: part <= Message;
                        Message, Tail: if (part == Message && key_step && seeding)
                            part <= Tail;
                        else begin
                            part <= OPad;
                        end
                        OPad: part <= Outer;
                        Outer: begin
                            part <= IPad;
                            if (key_step) key <= digest;
                            else value <= digest;
                            case (op)
                                Key0: op <= Value0;
                                Value0: if (seeding) op <= Key1;
                                else begin
                                    // Release only after the post-generation update.
                                    requests <= requests + 1'b1;
                                    index <= 0;
                                    state <= Deliver;
                                end
                                Key1: op <= Value1;
                                Value1: begin
                                    initialized <= 1;
                                    requests <= 0;
                                    seeding <= 0;
                                    state <= Idle;
                                end
                                Generate: begin
                                    index <= 0;
                                    state <= Store;
                                    chunk <= chunk + 1'b1;
                                    if (&chunk) op <= Key0;
                                end
                                default: ;
                            endcase
                        end
                        default: ;
                    endcase
                end
                Store: begin
                    index <= index + 1'b1;
                    if (&index[2:0]) state <= Fill;
                end
                Deliver: if (ready) begin
                    index <= index + 1'b1;
                    if (&index) state <= Idle;
                end
                default: state <= Idle;
            endcase
        end
    end
endmodule
`default_nettype wire
