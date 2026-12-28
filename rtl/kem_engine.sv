// Fixed-function ML-KEM-768 key generation, encapsulation and decapsulation. The controller
// has no CPU port. Only the public key and ciphertext memories cross to MMIO.
// Each arithmetic pair is {share1,share0}, 12 bits per share. Boolean pairs
// use the same order with 32 bits per share.
`default_nettype none
`timescale 1ns/1ps
module kem_engine (
    input wire clk, rst_n, start, keygen, encaps, wipe_req,
    output wire done, clean, abort_op,
    input wire entropy_valid, entropy_fail,
    input wire [31:0] entropy_word,
    output wire entropy_ready,
    input wire pair_ready, key_valid,
    output wire pair_valid, key_ready,
    input wire [31:0] key0, key1,
    output logic [31:0] pair0, pair1,
`ifdef QUARC_SE_SKY130
    input wire ct_re, pk_re,
`endif
    input wire ct_we, pk_we,
    input wire [8:0] pk_write_addr, ct_read_addr,
    output wire [31:0] ct_result,
    input wire [8:0] ct_addr, pk_addr,
    input wire [31:0] ct_data,
    output wire [31:0] pk_data,
    output logic [255:0] session0, session1
);
    typedef enum logic [5:0] {
        ScrubStart, Scrub, Quiet, Idle, Receive, ReceiveHigh, Seed, Warm,
        HashStart, Absorb, Digest, NoiseWord, NoiseBit, NoiseWait, Matrix,
        Fwd, Mul, Inv, Transform, ReadPoly, StorePoly, NextProduct,
        LoadB, LoadBWrite, Unpack, UnpackWord, Coeff, Pack, PackWord,
        MsgBit, MsgWait, RangeStart, RangeWait, Fold, FoldWait, NextRow,
        Transfer, TransferHigh, TransferRead, TransferLatch, TransferSend, Select, Selected,
        Complete, Failed, MatrixWord, PublicDigest, PackFetch, PublishSession, PackScale, PackEncode
    } state_t;
    typedef enum logic [2:0] {Condition, Expand, Noise, SampleA, HashPk, Derive, Reject} hash_t;
    typedef enum logic [2:0] {Secret, ErrorPoly, Decrypt, Encrypt, Product} phase_t;
    wire h_ready, h_valid, h_clean;
    wire cbd_valid;
    wire [11:0] decompressed;
    wire [23:0] cbd_pair;
    logic checking;
    state_t state, after_ntt;
    hash_t hash;
    phase_t phase;
    logic [1:0] row, col;
`ifndef QUARC_SE_SKY130
    logic [23:0] vec [0:767], acc [0:255];
`endif
    logic [9:0] num;
    logic [7:0] k;
    logic [5:0] bits_left;
    logic [43:0] packed_bits;
    logic [63:0] holding;
    logic [31:0] noise0, noise1;
    logic [9:0] scrub_pos;
    logic ntt_clean;
    wire clearing = state == ScrubStart || state == Scrub || state == Quiet;
    // The NTT core uses asynchronous reset. Register the abort pulse to
    // avoid driving its reset tree directly from a multi-bit state decoder.
    logic ntt_reset_n;
    always_ff @(posedge clk) begin
        ntt_reset_n <= rst_n && !(wipe_req && !clearing);
    end
    assign abort_op = entropy_fail || state == Failed;
    assign done = state == Complete && !abort_op;
    assign clean = state == Quiet;
    assign pair_valid = state == TransferSend;
    assign key_ready = state == Receive;
    assign entropy_ready = state == Seed || (state == Absorb && hash == Condition && num < 48 && h_ready);

    function automatic [11:0] plus_q(input [11:0] x, y);
        logic [12:0] t;
        t = {1'b0,x} + {1'b0,y};
        plus_q = 12'(t >= 13'd3329 ? t - 13'd3329 : t);
    endfunction
    function automatic [11:0] minus_q(input [11:0] x, y);
        logic [12:0] t;
        t = {1'b0,x} - {1'b0,y};
        minus_q = t[12] ? 12'(t + 13'd3329) : t[11:0];
    endfunction
    function automatic [11:0] half_q(input [11:0] x);
        half_q = 12'(({1'b0,x} + (x[0] ? 13'd3329 : 13'd0)) >> 1);
    endfunction
    function automatic [23:0] add_pair(input [23:0] x, y);
        add_pair = {plus_q(x[23:12],y[23:12]), plus_q(x[11:0],y[11:0])};
    endfunction

    // SHAKE256 conditions 1536 fresh health-tested bits for d and z. A
    // disjoint five-word seed drives the mask generator on every command.
    wire [63:0] rnd;
    wire random_ok;
    mask_prng masks (
        .clk(clk), .rst_n(rst_n && !clearing), .seed_we(state == Seed && entropy_valid),
        .seed(entropy_word), .warming(), .valid(random_ok), .ready(1'b1), .rnd(rnd)
    );
    logic [63:0] d [0:7], z [0:7], sigma [0:7], message [0:7], candidate [0:7], fallback [0:7];
    logic [31:0] rho [0:7], digest [0:7];
`ifndef QUARC_SE_SKY130
    logic [31:0] pk [0:295], ct [0:271];
`endif
    logic [8:0] cursor;
    wire [2:0] word_idx = num[2:0];
`ifdef QUARC_SE_SKY130
    wire [31:0] pk_word, ct_word;
    wire [23:0] sum;
`else
    wire [23:0] sum = acc[k];
    wire [31:0] pk_word = pk[cursor];
    wire [31:0] ct_word = ct[cursor];
    assign pk_data = pk[pk_addr];
    assign ct_result = ct[ct_read_addr];
    always_ff @(posedge clk) begin
        if (ct_we) ct[ct_addr] <= ct_data;
        else if (state == PackWord && encaps) ct[cursor] <= packed_bits[31:0];
    end

`endif
    wire [63:0] h_out;
    // Only public matrix words, rho and H(ek) can enter these registers.
    // Avoid a continuously active XOR on secret sponge outputs.
    (* keep *) logic [63:0] public_pair;
    (* keep *) logic [23:0] public_coeff;
    wire [31:0] public_word = public_pair[31:0] ^ public_pair[63:32];
    wire publish = hash == HashPk || (hash == Expand && num < 8);
    always_ff @(posedge clk) begin
        if (rst_n && h_valid && ((state == Digest && publish) ||
            (state == Matrix && bits_left < 12))) public_pair <= h_out;
        else public_pair <= 0;
        if (rst_n && state == PackFetch) public_coeff <= sum;
        else public_coeff <= 0;
    end
    wire [5:0] rate = hash == SampleA ? 42 : (hash == Derive || hash == Expand) ? 18 : 34;
    wire [7:0] nonce = phase == Secret ? {6'b0,col} : {6'b0,row} + 8'd3;
    wire [7:0] ai = {6'b0, keygen ? row : col};
    wire [7:0] aj = {6'b0, keygen ? col : row};
    logic [63:0] h_in;
    logic h_last;
    wire push = state == Absorb && (hash != Condition || num == 48 || entropy_valid);
    wire pop = state == Digest || state == NoiseWord || (state == Matrix && bits_left < 12);
    always_comb begin
        h_in = 0;
        h_last = 0;
        case (hash)
            Condition: begin
                h_last = num == 48;
                h_in = h_last ? 64'h1f : {32'b0,entropy_word};
            end
            Expand: begin
                h_last = num == 8;
                h_in = h_last ? 64'h0603 : d[word_idx];
            end
            Noise: begin
                h_last = num == 8;
                h_in = h_last ? {48'b0,8'h1f,nonce} : sigma[word_idx];
            end
            SampleA: begin
                h_last = num == 8;
                h_in = h_last ? {40'b0,8'h1f,ai,aj} : {32'b0,rho[word_idx]};
            end
            HashPk: begin
                h_last = num == 296;
                h_in = h_last ? 64'h06 : {32'b0,pk_word};
            end
            Derive: begin
                h_last = num == 16;
                h_in = h_last ? 64'h06 : num < 8 ? message[word_idx] : {32'b0,digest[word_idx]};
            end
            Reject: begin
                h_last = num == 280;
                h_in = h_last ? 64'h1f : num < 8 ? z[word_idx] : {32'b0,ct_word};
            end
            default: ;
        endcase
    end
    kem_sponge sponge (
        .clk(clk), .rst_n(rst_n), .start(state == HashStart), .wipe(state == ScrubStart),
        .rate(rate), .din(h_in), .rnd(rnd), .push(push), .last(h_last), .pop(pop),
        .ready(h_ready), .valid(h_valid), .clean(h_clean), .dout(h_out)
    );

    // One coefficient per address. The same vector RAM holds s-hat during
    // decryption and y-hat during the subsequent re-encryption.

    wire [9:0] vec_addr = {col,k};
    logic [23:0] vec_q;

    wire [11:0] joined = plus_q(public_coeff[11:0], public_coeff[23:12]);
    // Publish only the final ciphertext during encapsulation. The compare
    // path for decapsulation never enters PackFetch or Pack.
    wire [5:0] pack_width = keygen ? 12 : row == 3 ? 4 : 10;
    // Split modular addition, compression and variable shifting across
    // clock edges. Only final public coefficients reach this pipeline.
    logic [11:0] coefficient, encoded;
    wire [21:0] numerator = (row == 3 ? {6'b0,coefficient,4'b0} :
                                         {coefficient,10'b0}) + 22'd1664;
    wire [41:0] reciprocal = numerator * 20'd645084;
    always_ff @(posedge clk) begin
        coefficient <= rst_n && state == PackScale ? joined : 0;
        if (rst_n && state == PackEncode)
            encoded <= keygen ? coefficient : row == 3 ?
                       {8'b0,reciprocal[34:31]} : {2'b0,reciprocal[40:31]};
        else encoded <= 0;
    end
    wire [23:0] n_out;
    wire n_done;
    wire n_write = (state == NoiseWait && cbd_valid && phase != Encrypt) ||
                   (state == Matrix && bits_left >= 12 && packed_bits[11:0] < 3329) ||
                   (state == Coeff && row != 3) || state == LoadBWrite ||
                   (state == Coeff && phase == Product);
    wire [2:0] n_op = state == Fwd ? 1 : state == Inv ? 2 : state == Mul ? 3 : 4;
    wire [11:0] pub_coeff = state == Matrix ? packed_bits[11:0] :
                            phase == Decrypt ? decompressed : packed_bits[11:0];
    wire [23:0] n_in = state == NoiseWait ? cbd_pair : state == LoadBWrite ? vec_q :
                       {pub_coeff,pub_coeff};
    kem_ntt transforms (
        .clk(clk), .rst_n(ntt_reset_n),
        .start(state == Fwd || state == Mul || state == Inv || (state == Scrub && scrub_pos == 0)),
        .op(n_op), .done(n_done), .req(n_write || state == ReadPoly), .we(n_write),
        .addr({state == LoadBWrite,k}), .din(n_in), .dout(n_out)
    );

    // Reuse CBD with three zero bits to convert a single message bit to an
    // arithmetic pair. Halving that pair gives Decompress_1(m).
    wire [63:0] msg_word = message[k[7:5]];
    cbd_masked sampler (
        .clk(clk), .rst_n(rst_n && !clearing), .in_ready(),
        .in_valid(state == NoiseBit || state == MsgBit),
        .bits0(state == MsgBit ? {3'b0,msg_word[{1'b0,k[4:0]}]} : noise0[3:0]),
        .bits1(state == MsgBit ? {3'b0,msg_word[{1'b1,k[4:0]}]} : noise1[3:0]),
        .rnd(rnd[31:0]), .out_valid(cbd_valid), .coef0(cbd_pair[11:0]), .coef1(cbd_pair[23:12])
    );
    wire [5:0] width = phase == Product && row == 3 && !checking ? 12 : row == 3 ? 4 : 10;
    wire [9:0] y = row == 3 ? {6'b0,packed_bits[3:0]} : packed_bits[9:0];
    wire [22:0] scaled = y * 3329;
    assign decompressed = row == 3 ? 12'((scaled + 23'd8) >> 4) : 12'((scaled + 23'd512) >> 10);
    // Exact compression intervals including the wraparound interval at y=0.
    wire [22:0] lower = scaled + (row == 3 ? 23'd51615 : 23'd3408255);
    wire [22:0] upper = lower + 3329;
    wire [12:0] a = row == 3 ? lower[16:4] : lower[22:10];
    wire [12:0] b = row == 3 ? upper[16:4] : upper[22:10];
    wire [11:0] lo = a >= 3329 ? 12'(a-3329) : a[11:0];
    wire range_valid, match0, match1;
    range_masked compare (
        .clk(clk), .rst_n(rst_n && !clearing), .in_ready(),
        .in_valid(state == RangeStart), .w0(sum[11:0]), .w1(sum[23:12]),
        .lo(checking ? lo : 12'd833), .width(checking ? 12'(b-a) : 12'd1664),
        .rnd(rnd[8:0]), .out_valid(range_valid), .in0(match0), .in1(match1)
    );
    logic ok0, ok1, bit0, bit1;
    wire [63:0] delta = candidate[word_idx] ^ fallback[word_idx];
    wire [31:0] and0, and1;
    keccak_dom_and #(.W(32)) select_and (
        .clk(clk), .rst_n(rst_n && !clearing), .en(state == Fold || state == Select),
        .a0({32{ok0}}), .a1({32{ok1}}),
        .b0(state == Fold ? {32{bit0}} : delta[31:0]),
        .b1(state == Fold ? {32{bit1}} : delta[63:32]),
        .r(rnd[31:0]), .q0(and0), .q1(and1)
    );

    // Keep the RAM writes in single clocked processes. Scrub uses the same
    // ports as normal operation, including after a reset mid-command.
    wire [23:0] received = state == Receive ?
        {key1[11:0],key0[11:0]} : {holding[59:48],holding[27:16]};
    wire [23:0] msg_pair = {half_q(cbd_pair[23:12]),half_q(cbd_pair[11:0])};
`ifdef QUARC_SE_SKY130
    `include "asic/se/kem_memories.svh"
`else
    always_ff @(posedge clk) begin
        vec_q <= (state == LoadB || state == Transfer || state == TransferRead) && col < 3 ? vec[vec_addr] : 0;
        if (state == Scrub) vec[scrub_pos] <= 0;
        else if ((state == Receive && key_valid && num < 384) ||
                 (state == ReceiveHigh && num < 384))
            vec[{num[8:0],state == ReceiveHigh}] <= received;
        else if (state == StorePoly && phase == Secret) vec[vec_addr] <= n_out;

        if (state == Scrub) acc[scrub_pos[7:0]] <= 0;
        else if (state == StorePoly && phase != Secret)
            acc[k] <= phase == ErrorPoly ? n_out : add_pair(sum,n_out);
        else if (state == NoiseWait && cbd_valid && phase == Encrypt) acc[k] <= cbd_pair;
        else if (state == Coeff && phase == Decrypt && row == 3)
            acc[k] <= {minus_q(0,sum[23:12]),minus_q(decompressed,sum[11:0])};
        else if (state == MsgWait && cbd_valid) acc[k] <= add_pair(sum,msg_pair);

        if (pk_we) pk[pk_write_addr] <= ct_data;
        else if (state == PackWord && keygen) pk[cursor] <= packed_bits[31:0];
        else if (state == PublicDigest && hash == Expand && num < 8)
            pk[{6'd36,word_idx}] <= public_word;
        else if (state == Receive && key_valid && num >= 396)
            pk[(num-396)*2] <= key0;
        else if (state == ReceiveHigh && num >= 396)
            pk[(num-396)*2+1] <= holding[63:32];
    end

`endif
    // All non-public scratch registers are cleared before acknowledging wipe.
    always_ff @(posedge clk) begin
        if (!rst_n || (wipe_req && !clearing)) begin
            state <= ScrubStart;
            phase <= Secret;
            hash <= Condition;
            after_ntt <= Idle;
            {row,col,k,num,cursor,bits_left,packed_bits,holding} <= '0;
            {checking,ok0,ok1,bit0,bit1,noise0,noise1,pair0,pair1} <= '0;
            scrub_pos <= 0;
            ntt_clean <= 0;
            if (!rst_n || state != Complete || abort_op || keygen)
                {session0,session1} <= '0;
        end else case (state)
            ScrubStart: state <= Scrub;
            Scrub: begin
                if (n_done) ntt_clean <= 1;
                d[word_idx] <= 0;
                z[word_idx] <= 0;
                sigma[word_idx] <= 0;
                message[word_idx] <= 0;
                candidate[word_idx] <= 0;
                fallback[word_idx] <= 0;
                rho[word_idx] <= 0;
                digest[word_idx] <= 0;
                num <= num + 1'b1;
                if (scrub_pos == 767) begin
                    if (ntt_clean && h_clean) state <= Quiet;
                end else scrub_pos <= scrub_pos + 1'b1;
            end
            Quiet: if (!wipe_req) state <= Idle;
            Idle: if (start) begin
                {session0,session1} <= '0;
                num <= 0;
                ok0 <= 1;
                ok1 <= 0;
                if (keygen || encaps) state <= Seed;
                else state <= Receive;
            end
            Receive: if (key_valid) begin
                holding <= {key1,key0};
                if (num >= 384 && num < 392) z[word_idx] <= {key1,key0};
                if (num >= 392 && num < 396) digest[{num[1:0],1'b0}] <= key0;
                state <= ReceiveHigh;
            end
            ReceiveHigh: begin
                if (num >= 392 && num < 396) digest[{num[1:0],1'b1}] <= holding[63:32];
                if (num >= 540) begin
                    rho[{num[1:0],1'b0}] <= holding[31:0];
                    rho[{num[1:0],1'b1}] <= holding[63:32];
                end
                if (num == 543) begin
                    num <= 0;
                    state <= Seed;
                end else begin
                    num <= num + 1'b1;
                    state <= Receive;
                end
            end
            Seed: if (entropy_valid) begin
                num <= num + 1'b1;
                if (num == 4) state <= Warm;
            end
            Warm: if (random_ok) begin
                row <= 0;
                col <= 0;
                if (keygen || encaps) begin
                    hash <= Condition;
                    state <= HashStart;
                end else begin
                    phase <= Decrypt;
                    cursor <= 0;
                    state <= Unpack;
                end
            end
            HashStart: begin
                num <= 0;
                cursor <= 0;
                bits_left <= 0;
                packed_bits <= 0;
                k <= 0;
                state <= Absorb;
            end
            Absorb: if (h_ready && push) begin
                num <= num + 1'b1;
                if (hash == HashPk || (hash == Reject && num >= 8)) cursor <= cursor + 1'b1;
                if (encaps && hash == HashPk && num >= 288 && num < 296)
                    rho[word_idx] <= pk_word;
                if (h_last) begin
                    num <= 0;
                    case (hash)
                        Noise: state <= NoiseWord;
                        SampleA: state <= Matrix;
                        default: state <= Digest;
                    endcase
                end
            end
            Digest, PublicDigest: if (state == Digest && h_valid && publish) begin
                state <= PublicDigest;
            end else if (state == PublicDigest || h_valid) begin
                state <= Digest;
                num <= num + 1'b1;
                case (hash)
                    Condition: begin
                        if (encaps) message[word_idx] <= h_out;
                        else if (num < 8) d[word_idx] <= h_out;
                        else z[word_idx] <= h_out;
                        if (encaps && num == 7) begin
                            hash <= HashPk;
                            state <= HashStart;
                        end else if (num == 15) begin
                            hash <= Expand;
                            state <= HashStart;
                        end
                    end
                    Expand, Derive: begin
                        if (num >= 8) sigma[word_idx] <= h_out;
                        else if (hash == Expand) rho[word_idx] <= public_word;
                        else candidate[word_idx] <= h_out;
                        if (num == 15) begin
                            row <= 0;
                            col <= 0;
                            phase <= Secret;
                            hash <= Noise;
                            state <= HashStart;
                        end
                    end
                    HashPk: begin
                        digest[word_idx] <= public_word;
                        if (num == 7) begin
                            num <= 0;
                            col <= 0;
                            k <= 0;
                            if (encaps) begin
                                hash <= Derive;
                                state <= HashStart;
                            end else state <= Transfer;
                        end
                    end
                    Reject: begin
                        fallback[word_idx] <= h_out;
                        if (num == 7) begin
                            num <= 0;
                            state <= Select;
                        end
                    end
                    default: state <= Failed;
                endcase
            end
            NoiseWord: if (h_valid) begin
                {noise1,noise0} <= h_out;
                state <= NoiseBit;
            end
            NoiseBit: state <= NoiseWait;
            NoiseWait: if (cbd_valid) begin
                noise0 <= noise0 >> 4;
                noise1 <= noise1 >> 4;
                k <= k + 1'b1;
                if (k == 255) begin
                    if (phase == Encrypt) begin
                        col <= 0;
                        phase <= Product;
                        state <= NextProduct;
                    end else begin
                        state <= Fwd;
                        after_ntt <= ReadPoly;
                    end
                end else if (k[2:0] == 7) state <= NoiseWord;
                else state <= NoiseBit;
            end
            // Public matrix rejection sampling consumes an unbounded XOF.
            Matrix: if (bits_left < 12) begin
                if (h_valid) state <= MatrixWord;
            end else begin
                packed_bits <= packed_bits >> 12;
                bits_left <= bits_left - 12;
                if (packed_bits[11:0] < 3329) begin
                    k <= k + 1'b1;
                    if (k == 255) state <= LoadB;
                end
            end
            MatrixWord: begin
                packed_bits <= packed_bits | ({12'b0,public_word} << bits_left);
                bits_left <= bits_left + 32;
                state <= Matrix;
            end
            Fwd, Mul, Inv: state <= Transform;
            Transform: if (n_done) begin
                state <= after_ntt;
                if (after_ntt == Inv) after_ntt <= ReadPoly;
            end
            ReadPoly: state <= StorePoly;
            StorePoly: begin
                k <= k + 1'b1;
                if (k != 255) state <= ReadPoly;
                else case (phase)
                    Secret: begin
                        if (col == 2) begin
                            col <= 0;
                            if (keygen) phase <= ErrorPoly;
                            else phase <= Encrypt;
                        end else col <= col + 1'b1;
                        hash <= Noise;
                        state <= HashStart;
                    end
                    ErrorPoly: begin
                        col <= 0;
                        phase <= Product;
                        state <= NextProduct;
                    end
                    Decrypt: begin
                        row <= row + 1'b1;
                        if (col < 2) col <= col + 1'b1;
                        state <= Unpack;
                    end
                    Product: begin
                        if (col != 2) begin
                            col <= col + 1'b1;
                            state <= NextProduct;
                        end else if (keygen || (encaps && row != 3)) begin
                            cursor <= keygen ? row*96 : row*80;
                            bits_left <= 0;
                            packed_bits <= 0;
                            state <= PackFetch;
                        end else if (row == 3) state <= MsgBit;
                        else begin
                            cursor <= row*80;
                            checking <= 1;
                            state <= Unpack;
                        end
                    end
                    default: state <= Failed;
                endcase
            end
            NextProduct: begin
                checking <= 0;
                if (row == 3) begin
                    cursor <= col*96;
                    state <= Unpack;
                end else begin
                    hash <= SampleA;
                    state <= HashStart;
                end
            end
            LoadB: state <= LoadBWrite;
            LoadBWrite: begin
                k <= k + 1'b1;
                if (k == 255) begin
                    state <= Mul;
                    if (keygen) after_ntt <= ReadPoly;
                    else after_ntt <= Inv;
                end else state <= LoadB;
            end
            PackFetch: state <= PackScale;
            PackScale: state <= PackEncode;
            PackEncode: state <= Pack;
            Pack: begin
                packed_bits <= packed_bits | ({32'b0,encoded} << bits_left);
                bits_left <= bits_left + pack_width;
                k <= k + 1'b1;
                if (bits_left + pack_width >= 32) state <= PackWord;
                else state <= PackFetch;
            end
            PackWord: begin
                cursor <= cursor + 1'b1;
                bits_left <= bits_left - 32;
                packed_bits <= packed_bits >> 32;
                if (k == 0) state <= NextRow;
                else state <= PackFetch;
            end
            Unpack: begin
                bits_left <= 0;
                packed_bits <= 0;
                k <= 0;
                state <= UnpackWord;
            end
            UnpackWord: if (bits_left < width) begin
                packed_bits <= packed_bits | ({12'b0,(width == 12 ? pk_word : ct_word)} << bits_left);
                bits_left <= bits_left + 32;
                cursor <= cursor + 1'b1;
            end else if (checking) state <= RangeStart;
            else state <= Coeff;
            Coeff: begin
                bits_left <= bits_left - width;
                packed_bits <= packed_bits >> width;
                k <= k + 1'b1;
                if (encaps && width == 12 && packed_bits[11:0] >= 3329) state <= Failed;
                else if (k != 255) state <= UnpackWord;
                else if (phase == Product) state <= LoadB;
                else if (row == 3) state <= RangeStart;
                else begin
                    state <= Fwd;
                    after_ntt <= LoadB;
                end
            end
            MsgBit: state <= MsgWait;
            MsgWait: if (cbd_valid) begin
                k <= k + 1'b1;
                if (k == 255) begin
                    cursor <= 240;
                    if (encaps) begin
                        bits_left <= 0;
                        packed_bits <= 0;
                        state <= PackFetch;
                    end else begin
                        checking <= 1;
                        state <= Unpack;
                    end
                end else state <= MsgBit;
            end
            RangeStart: state <= RangeWait;
            RangeWait: if (range_valid) begin
                if (checking) begin
                    bit0 <= match0;
                    bit1 <= match1;
                    state <= Fold;
                end else begin
                    message[k[7:5]][{1'b0,k[4:0]}] <= match0;
                    message[k[7:5]][{1'b1,k[4:0]}] <= match1;
                    k <= k + 1'b1;
                    if (k == 255) begin
                        hash <= Derive;
                        state <= HashStart;
                    end else state <= RangeStart;
                end
            end
            Fold: state <= FoldWait;
            FoldWait: begin
                ok0 <= and0[0];
                ok1 <= and1[0];
                bits_left <= bits_left - width;
                packed_bits <= packed_bits >> width;
                k <= k + 1'b1;
                if (k == 255) state <= NextRow;
                else state <= UnpackWord;
            end
            NextRow: begin
                row <= row + 1'b1;
                col <= 0;
                checking <= 0;
                if (keygen && row == 2) hash <= HashPk;
                else if (!keygen && row == 3) hash <= Reject;
                else begin
                    hash <= Noise;
                    if (keygen) phase <= ErrorPoly;
                    else phase <= Encrypt;
                end
                if (encaps && row == 3) begin
                    num <= 0;
                    state <= PublishSession;
                end else state <= HashStart;
            end
            PublishSession: begin
                session0[word_idx*32+:32] <= candidate[word_idx][31:0];
                session1[word_idx*32+:32] <= candidate[word_idx][63:32];
                num <= num + 1'b1;
                if (num == 7) state <= Complete;
            end
            // Slot stream: s-hat pairs, z, then the public H(ek) and ek.
            Transfer: begin
                if (num >= 396) cursor <= 9'((num-10'd396) << 1);
                state <= TransferHigh;
            end
            TransferHigh: begin
                if (num < 384) begin
                    pair0[15:0] <= {4'b0,vec_q[11:0]};
                    pair1[15:0] <= {4'b0,vec_q[23:12]};
                    k <= k + 1'b1;
                end else if (num < 392) {pair1,pair0} <= z[word_idx];
                else if (num < 396) begin
                    pair0 <= digest[{num[1:0],1'b0}];
                    pair1 <= digest[{num[1:0],1'b1}];
                end else begin
                    pair0 <= pk_word;
                    cursor <= cursor + 1'b1;
                end
                state <= TransferRead;
            end
            TransferRead: state <= TransferLatch;
            TransferLatch: begin
                if (num < 384) begin
                    pair0[31:16] <= {4'b0,vec_q[11:0]};
                    pair1[31:16] <= {4'b0,vec_q[23:12]};
                end else if (num >= 396) pair1 <= pk_word;
                state <= TransferSend;
            end
            TransferSend: if (pair_ready) begin
                num <= num + 1'b1;
                if (num < 384) begin
                    k <= k + 1'b1;
                    if (k == 255) col <= col + 1'b1;
                end
                if (num == 543) state <= Complete;
                else state <= Transfer;
            end
            Select: state <= Selected;
            Selected: begin
                session0[word_idx*32+:32] <= and0 ^ fallback[word_idx][31:0];
                session1[word_idx*32+:32] <= and1 ^ fallback[word_idx][63:32];
                num <= num + 1'b1;
                if (num == 7) state <= Complete;
                else state <= Select;
            end
            Complete: ;
            default: state <= Failed;
        endcase
        // A health alarm also retires a session held between operations.
        if (entropy_fail) {session0,session1} <= '0;
    end
`ifdef KEM_CLEANUP_PROOF
    `include "kem_cleanup.svh"
`endif
`ifdef KEM_SCRUB_PROOF
    `include "kem_scrub.svh"
`endif
endmodule
`default_nettype wire
