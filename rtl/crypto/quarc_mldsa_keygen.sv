// SPDX-License-Identifier: CERN-OHL-P-2.0
// FIPS 204 KeyGen_internal for ML-DSA-65. Private subsystem only.
// The signer port must terminate inside the private signing boundary.
`timescale 1ns/1ps
`default_nettype none
module quarc_mldsa_keygen (
    input wire clk, rst_n, start, wipe_i, random_fail,
    input wire random_valid,
    input wire [31:0] random_word,
    output wire random_ready, idle, key_valid,
    input wire [10:0] public_addr,
    output wire [7:0] public_byte,
    input wire signer_read,
    input wire [11:0] signer_addr,
    output wire [7:0] signer_byte
);
    quarc_mldsa_keygen_core impl (.public_id(), .xof_request(), .xof_response(10'b0), .*);
endmodule

// Internal client. The private byte channel must stay inside the service.
module quarc_mldsa_keygen_core #(parameter bit ExternalXof = 0) (
    input wire clk, rst_n, start, wipe_i, random_fail,
    input wire random_valid,
    input wire [31:0] random_word,
    output wire random_ready, idle, key_valid,
    input wire [10:0] public_addr,
    output wire [7:0] public_byte,
    input wire signer_read,
    input wire [11:0] signer_addr,
    output wire [7:0] signer_byte,
    output wire [255:0] public_id,
    output wire [12:0] xof_request,
    input wire [9:0] xof_response
);
    typedef enum logic [5:0] {Erase, Idle, Request, Seed, Domain, CloseSeed, Expand,
        NewSecret, FeedSecret, CloseSecret, Draw, Nibble, Forward, WaitForward,
        ZeroRow, NewMatrix, FeedMatrix, CloseMatrix, Matrix, Product, WaitProduct,
        Inverse, WaitInverse, ReadRow, RoundRow, PackRow, NewTr, ReadPk, FeedPk,
        ClosePk, Tr, Scrub, Available} phase_t;
    phase_t phase;
    wire live = rst_n && !wipe_i && !random_fail;
    assign idle = live && phase == Idle;
    assign key_valid = live && phase == Available;
    assign random_ready = live && phase == Request;

    logic [11:0] pos;
    logic [7:0] idx;
    logic [2:0] row, col;
    logic [31:0] seed_word;
    logic [511:0] prime;
    logic [7:0] pair;
    logic upper;
    logic [3:0] previous, small_code;
    logic [15:0] sample;
    logic [1:0] part;
    logic [19:0] low_buf;
    logic [16:0] high_buf;
    logic [4:0] low_bits, high_bits;
    logic [11:0] low_addr, secret_addr;
    logic [10:0] high_addr;

    wire clear = phase == NewSecret || phase == NewMatrix || phase == NewTr ||
                 phase == Idle || phase == Erase || phase == Scrub || phase == Available;
    wire absorb = phase == Seed || phase == Domain || phase == FeedSecret ||
                  phase == FeedMatrix || phase == FeedPk;
    wire finish = phase == CloseSeed || phase == CloseSecret ||
                  phase == CloseMatrix || phase == ClosePk;
    wire take = phase == Expand || phase == Draw || phase == Matrix || phase == Tr;
    wire ready, valid;
    wire [7:0] octet;
    logic [7:0] incoming, pk_q, sk_q;
    wire [7:0] nonce = col < 5 ? {5'b0,col} : 8'd5+{5'b0,row};
    always_comb case (phase)
        Seed: incoming = seed_word[7:0];
        Domain: incoming = pos == 32 ? 6 : 5;
        FeedSecret: incoming = pos < 64 ? prime[8*pos[5:0]+:8] : pos == 64 ? nonce : 0;
        FeedMatrix: incoming = pos < 32 ? pk_q :
                               pos == 32 ? {5'b0,col} : {5'b0,row};
        default: incoming = pk_q;
    endcase
    if (ExternalXof) begin : external_engine
        assign xof_request = {clear,phase == NewMatrix,absorb,finish,take,incoming};
        assign {ready,valid,octet} = xof_response;
    end else begin : local_engine
        assign xof_request = 0;
        quarc_mldsa_xof xof (.clk, .rst_n(live), .clear, .shake128(phase == NewMatrix),
            .absorb, .finish, .take, .octet(incoming), .ready, .valid, .out(octet));
    end

    // Banks 0..4 retain NTT(s1). Bank 7 accumulates one matrix row.
    wire scrub = phase == Erase || phase == Scrub;
    wire [3:0] nibble = upper ? pair[7:4] : pair[3:0];
    wire accept = phase == Nibble && nibble <= 8;
    wire [22:0] coeff = (nibble <= 4 ? 23'd4 : 23'd8380421)-{19'd0,nibble};
    wire [22:0] result;
    wire poly_done;
    wire [10:0] addr = scrub ? pos[10:0] :
        {(phase == ZeroRow || phase == Inverse || phase == ReadRow) ? 3'd7 : col,idx};
    quarc_mldsa_poly poly (.clk, .rst_n(live && !scrub),
        .start(phase == Forward || phase == Inverse || phase == Product),
        .op(phase == Product ? 2'd3 : phase == Inverse ? 2'd1 : 2'd0),
        .addr, .we(scrub || phase == ZeroRow || (accept && col < 5)),
        .data(phase == Product ? {pair[6:0],sample} : phase == Nibble ? coeff : 23'd0),
        .result, .done(poly_done));

    // Power2Round with low component in (-4096,4096].
    wire [23:0] sum = {1'b0,result} +
                      (small_code <= 4 ? 24'd4 : 24'd8380421)-{20'b0,small_code};
    wire [23:0] t = sum >= 8380417 ? sum-24'd8380417 : sum;
    wire [23:0] biased = t+24'd4095;
    wire [9:0] high = biased[22:13];
    wire [12:0] low_code = 13'd4096-t[12:0];

    logic [7:0] pk [0:1951], sk [0:4031];
    logic signer_return, public_return;
    wire read_sk = key_valid && signer_read && signer_addr < 4032;
    wire write_rho = phase == Expand && valid && pos < 32;
    wire write_key = phase == Expand && valid && pos >= 96;
    wire write_tr = phase == Tr && valid;
    // tr is SHAKE256(pk, 64). QuarcH02 uses its first 32 bytes,
    // most significant byte first. Capture only this public digest.
    logic [255:0] id_q;
    always_ff @(posedge clk) begin
        if (!live || phase == Erase) id_q <= 0;
        else if (write_tr && pos < 32) id_q <= {id_q[247:0],octet};
    end
    assign public_id = key_valid ? id_q : 0;
    wire write_small = accept && idx[0];
    wire write_low = phase == PackRow && low_bits >= 8;
    wire write_high = phase == PackRow && high_bits >= 8;
    wire [11:0] sk_addr = write_key ? pos-64 : write_tr ? pos+64 :
                           write_small ? secret_addr : write_low ? low_addr : pos;
    wire [10:0] pk_addr = write_high ? high_addr : pos[10:0];
    // Matrix expansion rereads rho from the first 32 public key bytes.
    // Prefetch byte zero in NewMatrix and hold the address on stalls.
    wire [10:0] pk_read_addr = phase == NewMatrix ? 0 :
        phase == FeedMatrix ? {6'b0,pos[4:0] + {4'b0,ready}} :
        phase == ReadPk || phase == FeedPk ? pos[10:0] :
        public_addr < 1952 ? public_addr : 0;
    always_ff @(posedge clk) begin
        if (phase == Erase || write_rho || write_key || write_tr || write_small || write_low)
            sk[sk_addr] <= phase == Erase ? 0 : write_small ? {nibble,previous} :
                           write_low ? low_buf[7:0] : octet;
        if ((phase == Erase && pos < 1952) || write_rho || write_high)
            pk[pk_addr] <= phase == Erase ? 0 : write_high ? high_buf[7:0] : octet;
        pk_q <= pk[pk_read_addr];
        sk_q <= read_sk ? sk[signer_addr] : 0;
        signer_return <= read_sk;
        public_return <= key_valid && public_addr < 1952;
    end
    assign public_byte = key_valid && public_return ? pk_q : 0;
    assign signer_byte = key_valid && signer_return ? sk_q : 0;

    always_ff @(posedge clk) begin
        if (!live || scrub || phase == Available) begin
            seed_word <= 0;
            prime <= 0;
            pair <= 0;
            previous <= 0;
            small_code <= 0;
            low_buf <= 0;
            high_buf <= 0;
            sample <= 0;
            upper <= 0;
        end
        if (!live) begin phase <= Erase; pos <= 0; end
        else case (phase)
            Erase, Scrub: begin
                pos <= pos+1'b1;
                if (phase == Erase && pos == 4031) phase <= Idle;
                if (phase == Scrub && pos == 2047) phase <= Available;
            end
            Idle: if (start) begin pos <= 0; phase <= Request; end
            Request: if (random_valid) begin seed_word <= random_word; phase <= Seed; end
            Seed: if (ready) begin
                seed_word <= seed_word >> 8;
                pos <= pos+1'b1;
                if (pos == 31) phase <= Domain;
                else if (&pos[1:0]) phase <= Request;
            end
            Domain: if (ready) begin
                pos <= pos+1'b1;
                if (pos == 33) phase <= CloseSeed;
            end
            CloseSeed: if (ready) begin pos <= 0; phase <= Expand; end
            Expand: if (valid) begin
                if (pos >= 32 && pos < 96) prime <= {octet,prime[511:8]};
                pos <= pos+1'b1;
                if (pos == 127) begin
                    col <= 0; row <= 0;
                    secret_addr <= 128; low_addr <= 1536; high_addr <= 32;
                    phase <= NewSecret;
                end
            end
            NewSecret: begin pos <= 0; phase <= FeedSecret; end
            FeedSecret: if (ready) begin
                pos <= pos+1'b1;
                if (pos == 65) phase <= CloseSecret;
            end
            CloseSecret: if (ready) begin idx <= 0; phase <= Draw; end
            Draw: if (valid) begin pair <= octet; upper <= 0; phase <= Nibble; end
            Nibble: begin
                upper <= !upper;
                if (upper) phase <= Draw;
                if (accept) begin
                    if (idx[0]) secret_addr <= secret_addr+1'b1;
                    else previous <= nibble;
                    if (col == 5) begin small_code <= nibble; phase <= ReadRow; end
                    else begin
                        idx <= idx+1'b1;
                        if (&idx) phase <= Forward;
                    end
                end
            end
            Forward: phase <= WaitForward;
            WaitForward: if (poly_done) begin
                if (col == 4) begin col <= 0; phase <= ZeroRow; end
                else begin col <= col+1'b1; phase <= NewSecret; end
            end
            ZeroRow: begin
                idx <= idx+1'b1;
                if (&idx) phase <= NewMatrix;
            end
            NewMatrix: begin pos <= 0; phase <= FeedMatrix; end
            FeedMatrix: if (ready) begin
                pos <= pos+1'b1;
                if (pos == 33) phase <= CloseMatrix;
            end
            CloseMatrix: if (ready) begin part <= 0; phase <= Matrix; end
            Matrix: if (valid) begin
                case (part)
                    0: begin sample[7:0] <= octet; part <= 1; end
                    1: begin sample[15:8] <= octet; part <= 2; end
                    default: begin
                        part <= 0; pair <= octet;
                        if ({octet[6:0],sample} < 23'd8380417) phase <= Product;
                    end
                endcase
            end
            Product: phase <= WaitProduct;
            WaitProduct: if (poly_done) begin
                idx <= idx+1'b1;
                phase <= Matrix;
                if (&idx) begin
                    col <= col+1'b1;
                    if (col == 4) phase <= Inverse; else phase <= NewMatrix;
                end
            end
            Inverse: phase <= WaitInverse;
            WaitInverse: if (poly_done) begin
                low_bits <= 0; high_bits <= 0; low_buf <= 0; high_buf <= 0;
                phase <= NewSecret;
            end
            ReadRow: phase <= RoundRow;
            RoundRow: begin
                low_buf <= low_buf | ({7'b0,low_code} << low_bits);
                high_buf <= high_buf | ({7'b0,high} << high_bits);
                low_bits <= low_bits+13; high_bits <= high_bits+10;
                phase <= PackRow;
            end
            PackRow: begin
                if (write_low) begin
                    low_buf <= low_buf >> 8; low_addr <= low_addr+1'b1; low_bits <= low_bits-8;
                end
                if (write_high) begin
                    high_buf <= high_buf >> 8; high_addr <= high_addr+1'b1; high_bits <= high_bits-8;
                end
                if (!write_low && !write_high) begin
                    idx <= idx+1'b1;
                    if (&idx) begin
                        row <= row+1'b1; col <= 0;
                        if (row == 5) phase <= NewTr; else phase <= ZeroRow;
                    end else if (upper) phase <= Nibble; else phase <= Draw;
                end
            end
            NewTr: begin pos <= 0; phase <= ReadPk; end
            ReadPk: phase <= FeedPk;
            FeedPk: if (ready) begin
                pos <= pos+1'b1;
                if (pos == 1951) phase <= ClosePk; else phase <= ReadPk;
            end
            ClosePk: if (ready) begin pos <= 0; phase <= Tr; end
            Tr: if (valid) begin
                pos <= pos+1'b1;
                if (pos == 63) begin pos <= 0; phase <= Scrub; end
            end
            Available: ;
            default: begin phase <= Erase; pos <= 0; end
        endcase
    end
endmodule
`default_nettype wire
