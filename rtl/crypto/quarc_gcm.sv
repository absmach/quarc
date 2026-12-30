// SPDX-License-Identifier: CERN-OHL-P-2.0
// Private packet engine. The caller owns per-key nonce allocation and grant.
`timescale 1ns/1ps
`default_nettype none
module quarc_gcm #(
    parameter integer BlockBits = 8 // 1..12, 16 bytes per block
) (
    output wire gcm_clean,
    input wire clk, rst_n, grant, abort_op, start, decrypt,
    input wire [255:0] key,
    input wire [95:0] iv,
    input wire [15:0] aad_bytes, data_bytes,
    input wire [127:0] expected_tag,
    output wire ready,
    output logic done, error,
    // AAD then payload, MSB first. Mark the end of each nonempty section.
    input wire in_valid, in_aad, in_last,
    input wire [127:0] in_data,
    output wire in_ready,
    // Encryption appends one tag beat. Decryption emits only verified data.
    input wire out_ready,
    output wire out_valid, out_tag, out_last,
    output wire [4:0] out_bytes,
    output wire [127:0] out_data
);
    localparam integer Blocks = 1 << BlockBits;
    typedef enum logic [3:0] {Scrub, Idle, HashKey, WaitHash, Mask, WaitMask,
        Header, Payload, Counter, WaitCounter, Multiply, Length, Check,
        Fetch, Send, Tag} phase_t;
    typedef enum logic [1:0] {AadBlock, DataBlock, SizeBlock} kind_t;
    phase_t phase;
    kind_t kind;
    logic [BlockBits-1:0] idx;
    logic reading;
    logic [255:0] secret;
    logic [95:0] nonce;
    logic [15:0] alen, size, remaining;
    logic [127:0] tag_in, h, mask, data, y, x, v, z, q;
    logic [4:0] step;
    wire active = phase != Scrub && phase != Idle;
    wire live = rst_n && grant && !abort_op;
    wire last_block = remaining <= 16;
    wire malformed = in_valid && in_ready &&
                     (in_aad != (phase == Header) || in_last != last_block);
    wire [127:0] tag = mask ^ y;
    wire reject = active && (!live || malformed ||
                  (phase == Check && reading && tag != tag_in));
    wire finish = (phase == Check && reading && size == 0) ||
                  (out_valid && out_ready && out_last);
    assign gcm_clean = phase == Idle;
    assign ready = live && phase == Idle;
    assign in_ready = live && (phase == Header || phase == Payload);
    assign out_valid = live && (phase == Send || phase == Tag);
    assign out_tag = out_valid && phase == Tag;
    assign out_last = out_valid && (out_tag || (reading && last_block));
    assign out_bytes = !out_valid ? 0 : out_tag || !last_block ? 5'd16 : remaining[4:0];
    assign out_data = !out_valid ? 0 : out_tag ? tag : q;

    wire [127:0] keep;
    for (genvar i=0;i<16;i++) begin : g_bytes
        assign keep[127-8*i -: 8] = {8{remaining > i}};
    end
    wire [31:0] counter = {{(32-BlockBits){1'b0}},idx} + 32'd2;
    wire aes_done;
    wire [127:0] aes_out, next_v, next_z;
    quarc_aes256 aes (
        .clk, .rst_n(live && active), .key(secret),
        .start(phase == HashKey || phase == Mask || phase == Counter),
        .block_in(phase == HashKey ? 128'b0 : {nonce,phase == Mask ? 32'd1 : counter}),
        .done(aes_done), .block_out(aes_out)
    );
    quarc_ghash_step multiply (
        .bits_i(x[127:124]), .v_i(v), .z_i(z), .v_o(next_v), .z_o(next_z)
    );

    wire [127:0] transformed = (data ^ aes_out) & keep;
    logic [127:0] quarantine [0:Blocks-1];
    always_ff @(posedge clk) begin
        if (phase == Scrub) quarantine[idx] <= 0;
        else if (live && phase == WaitCounter && aes_done) quarantine[idx] <= transformed;
        if (live && phase == Fetch) q <= quarantine[idx];
        else if (!live || phase != Send || out_ready) q <= 0;
    end

    always_ff @(posedge clk) begin
        done <= 0;
        error <= 0;
        if (!rst_n || reject || finish) begin
            done <= rst_n && finish && !reject;
            error <= rst_n && reject;
            phase <= Scrub;
            idx <= 0;
            secret <= 0;
            nonce <= 0;
            tag_in <= 0;
            data <= 0;
            h <= 0;
            mask <= 0;
            x <= 0;
            y <= 0;
            v <= 0;
            z <= 0;
            step <= 0;
        end else case (phase)
            Scrub: begin
                idx <= idx + 1'b1;
                if (&idx) phase <= Idle;
            end
            Idle: if (start && ready) begin
                if ({16'b0,data_bytes} > Blocks*16) error <= 1;
                else begin
                    secret <= key;
                    nonce <= iv;
                    reading <= decrypt;
                    tag_in <= expected_tag;
                    alen <= aad_bytes;
                    size <= data_bytes;
                    remaining <= aad_bytes != 0 ? aad_bytes : data_bytes;
                    phase <= HashKey;
                end
            end
            HashKey: phase <= WaitHash;
            WaitHash: if (aes_done) begin h <= aes_out; phase <= Mask; end
            Mask: phase <= WaitMask;
            WaitMask: if (aes_done) begin
                mask <= aes_out;
                if (alen != 0) phase <= Header;
                else if (size != 0) phase <= Payload;
                else phase <= Length;
            end
            Header: if (in_valid) begin
                x <= y ^ (in_data & keep);
                v <= h;
                kind <= AadBlock;
                phase <= Multiply;
            end
            Payload: if (in_valid) begin
                data <= in_data & keep;
                phase <= Counter;
            end
            Counter: phase <= WaitCounter;
            WaitCounter: if (aes_done) begin
                x <= y ^ (reading ? data : transformed);
                data <= 0;
                v <= h;
                kind <= DataBlock;
                phase <= Multiply;
            end
            Length: begin
                x <= y ^ {45'b0,alen,3'b0,45'b0,size,3'b0};
                v <= h;
                kind <= SizeBlock;
                phase <= Multiply;
            end
            Multiply: begin
                x <= x << 4;
                v <= next_v;
                z <= next_z;
                step <= step + 1'b1;
                if (&step) begin
                    y <= next_z;
                    z <= 0;
                    if (kind == SizeBlock) phase <= Check;
                    else if (last_block) begin
                        remaining <= size;
                        if (kind == AadBlock && size != 0) phase <= Payload;
                        else phase <= Length;
                    end else begin
                        remaining <= remaining - 16;
                        if (kind == AadBlock) phase <= Header;
                        else begin idx <= idx + 1'b1; phase <= Payload; end
                    end
                end
            end
            Check: begin
                idx <= 0;
                if (size != 0) phase <= Fetch;
                else phase <= Tag;
            end
            Fetch: phase <= Send;
            Send: if (out_ready) begin
                if (last_block) phase <= Tag;
                else begin
                    idx <= idx + 1'b1;
                    remaining <= remaining - 16;
                    phase <= Fetch;
                end
            end
            Tag: ; // finish handles the final transfer
        endcase
    end

`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!rst_n);
        if (past_valid) begin
            if (phase == HashKey || phase == WaitHash || phase == Mask || phase == WaitMask)
                assert(remaining == (alen != 0 ? alen : size));
            if (phase == Length || phase == Check || (phase == Multiply && kind == SizeBlock))
                assert(remaining == size);
            if (phase == Fetch || phase == Send) begin
                assert(!reading || tag == tag_in);
                assert(remaining != 0);
            end
            if (phase == Tag) assert(!reading);
            if (out_valid) begin
                assert(live && !ready && !in_ready && out_bytes > 0 && out_bytes <= 16);
                if (reading) assert(!out_tag && tag == tag_in);
            end else assert({out_data,out_tag,out_last,out_bytes} == 0);
            if ($past(out_valid && !out_ready) && live) begin
                assert(out_valid);
                assert({out_data,out_tag,out_last,out_bytes} ==
                       $past({out_data,out_tag,out_last,out_bytes}));
            end
            if ($past(!rst_n || reject || finish)) begin
                assert(phase == Scrub && idx == 0);
                assert({secret,nonce,data,h,mask,x,y,v,z,q,tag_in} == 0);
            end
            if (phase == Idle && $past(phase) != Idle)
                assert($past(phase == Scrub && &idx));
            if (done) assert(!error && $past(live && finish && !reject));
            if ($past(phase == Check && reading && tag != tag_in && rst_n))
                assert(error && !done && !out_valid);
        end
    end
`endif
endmodule
`default_nettype wire
