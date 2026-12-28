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
    output wire start, first,
    output logic [511:0] block_out,
    input wire done,
    input wire [255:0] digest
);
    typedef enum logic [2:0] {Idle, Launch, WaitHash, Deliver} state_t;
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

    // Bit lengths include the 512-bit HMAC prefix. Seeded key updates
    // span two message blocks. The first takes 31 bytes of entropy.
    always @* begin
        case (part)
            IPad: block_out = {key,256'b0} ^ {64{8'h36}};
            Message: begin
                if (!key_step) block_out = {value,8'h80,184'b0,64'd768};
                else if (seeding) block_out = {value,separator,material[383:136]};
                else block_out = {value,separator,8'h80,176'b0,64'd776};
            end
            Tail: block_out = initialized ?
                {material[135:128],8'h80,432'b0,64'd1032} :
                {material[135:0],8'h80,304'b0,64'd1160};
            OPad: block_out = {key,256'b0} ^ {64{8'h5c}};
            default: block_out = {inner,8'h80,184'b0,64'd768};
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= Idle;
            op <= Key0;
            part <= IPad;
            initialized <= 0;
            seeding <= 0;
            requests <= 0;
            key <= 0;
            value <= {32{8'h01}};
            material <= 0;
            inner <= 0;
            result <= 0;
            chunk <= 0;
            index <= 0;
        end else case (state)
            Idle: if (seed_valid) begin
                material <= seed;
                seeding <= 1;
                op <= Key0;
                state <= Launch;
            end else if (ready && !need_seed) begin
                chunk <= 0;
                op <= Generate;
                state <= Launch;
            end
            Launch: state <= WaitHash;
            WaitHash: if (done) begin
                state <= Launch;
                case (part)
                    IPad: part <= Message;
                    Message, Tail: if (part == Message && key_step && seeding)
                        part <= Tail;
                    else begin
                        inner <= digest;
                        part <= OPad;
                    end
                    OPad: part <= Outer;
                    Outer: begin
                        part <= IPad;
                        inner <= 0;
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
                                material <= 0;
                                requests <= 0;
                                seeding <= 0;
                                state <= Idle;
                            end
                            Generate: begin
                                result <= {result[767:0],digest};
                                chunk <= chunk + 1'b1;
                                if (&chunk) op <= Key0;
                            end
                            default: ;
                        endcase
                    end
                    default: ;
                endcase
            end
            Deliver: if (ready) begin
                result <= result << 32;
                index <= index + 1'b1;
                if (&index) state <= Idle;
            end
            default: state <= Idle;
        endcase
    end
endmodule
`default_nettype wire
