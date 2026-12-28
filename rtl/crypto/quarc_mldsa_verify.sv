// SPDX-License-Identifier: CERN-OHL-P-2.0
// Pure ML-DSA-65 public verification, FIPS 204 Algorithms 3 and 8.
// Input bytes: pk[1952], signature[3309], context, message. All lengths
// are in bytes. Assert last on exactly the final accepted byte.
`timescale 1ns/1ps
`default_nettype none
module quarc_mldsa_verify #(
    parameter bit ScrubWorkspace = 0
) (
    input wire clk, rst_n, start, abort_i,
    input wire [31:0] message_bytes,
    input wire [7:0] context_bytes,
    input wire valid, last,
    input wire [7:0] octet,
    output wire ready, idle, done, verified,
    output wire [255:0] signer_o
);
    quarc_mldsa_verify_core #(.ScrubWorkspace(ScrubWorkspace)) impl (.xof_request(), .xof_response(10'b0), .*);
endmodule

// Internal client. The private byte channel must stay inside the service.
module quarc_mldsa_verify_core #(
    parameter bit ScrubWorkspace = 0, ExternalXof = 0
) (
    input wire clk, rst_n, start, abort_i,
    input wire [31:0] message_bytes,
    input wire [7:0] context_bytes,
    input wire valid, last,
    input wire [7:0] octet,
    output wire ready, idle, done, verified,
    output wire [255:0] signer_o,
    output wire [12:0] xof_request,
    input wire [9:0] xof_response
);
    typedef enum logic [5:0] {Idle, Pk, ClosePk, GetTr, NewMu, Prefix, Sig,
        Message, CloseMu, GetMu, Decode, Unpack, Transform, WaitTransform,
        ClearC, NewC, FeedC, EndC, Signs, Draw, Swap, Sign, BeginRow,
        InitialProduct, WaitInitial, NewMatrix, FeedMatrix, EndMatrix, Sample,
        AddProduct, WaitAdd, ReadW, LoadW, RoundW, RowEnd, Padding,
        NewHash, FeedMu, FetchW, FeedW, EndHash, Compare, Accept, Reject, Erase} state_t;
    state_t state;
    logic [32:0] remaining;
    logic [7:0] ctx;
    logic [12:0] pos, source;
    logic [7:0] idx;
    logic [2:0] row, col, bank;
    logic [7:0] packed_input [0:5199];
    logic [7:0] rho [0:31], challenge [0:47], hints [0:60], digest [0:63];
    logic [7:0] w1 [0:767];
    logic [7:0] packed_q, w_q;
    logic [27:0] buffer;
    logic [4:0] bits;
    logic [63:0] signs;
    logic [7:0] pick;
    logic [5:0] hint;
    logic [23:0] residue;
    logic [4:0] high;
    logic [3:0] low_nibble;
    logic mismatch;

    wire live = rst_n && !abort_i;
    wire erasing = ScrubWorkspace && state == Erase;
    assign idle = live && state == Idle;
    assign done = live && (state == Accept || state == Reject);
    assign verified = live && state == Accept;
    wire absorb_ready, output_valid;
    wire [7:0] squeezed;
    // First 32 bytes of tr = SHAKE256(pk, 64), first byte at MSB.
    // Bind authorization to exactly the key accepted by this transaction.
    logic [255:0] signer;
    always_ff @(posedge clk) begin
        if (!live || erasing || state == Idle) signer <= 0;
        else if (state == GetTr && output_valid && pos < 32)
            signer <= {signer[247:0],squeezed};
    end
    assign signer_o = verified ? signer : 0;
    assign ready = live && (state == Sig || ((state == Pk || state == Message) && absorb_ready));
    wire transfer = ready && valid;
    wire clear = erasing || state == Idle || state == NewMu || state == NewC ||
                 state == NewMatrix || state == NewHash;
    wire finish = state == ClosePk || state == CloseMu || state == EndC ||
                  state == EndMatrix || state == EndHash;
    wire absorb = ((state == Pk || state == Message) && valid) ||
                  state == Prefix || state == FeedC || state == FeedMatrix ||
                  state == FeedMu || state == FeedW;
    wire take = state == GetTr || state == GetMu || state == Signs ||
                state == Draw || state == Sample || state == Compare;
    logic [7:0] hash_byte;
    always_comb case (state)
        Prefix: hash_byte = pos < 64 ? digest[pos[5:0]] : pos == 64 ? 0 : ctx;
        FeedC: hash_byte = challenge[pos[5:0]];
        FeedMatrix: hash_byte = pos < 32 ? rho[pos[4:0]] :
                                pos == 32 ? {5'b0,col} : {5'b0,row};
        FeedMu: hash_byte = digest[pos[5:0]];
        FeedW: hash_byte = w_q;
        default: hash_byte = octet;
    endcase
    if (ExternalXof) begin : external_engine
        assign xof_request = {clear,state == NewMatrix,absorb,finish,take,hash_byte};
        assign {absorb_ready,output_valid,squeezed} = xof_response;
    end else begin : local_engine
        assign xof_request = 0;
        quarc_mldsa_xof xof (.clk, .rst_n(live), .clear, .shake128(state == NewMatrix),
            .absorb, .finish, .take, .octet(hash_byte), .ready(absorb_ready),
            .valid(output_valid), .out(squeezed));
    end

    wire decoding_t = bank == 6;
    wire [4:0] width = decoding_t ? 10 : 20;
    wire [19:0] code = buffer[19:0];
    wire [22:0] z = code <= 524288 ? 23'd524288-{3'b0,code} :
                    23'd8380417-({3'b0,code}-23'd524288);
    wire bad_z = code <= 196 || code >= 1048380;
    wire [22:0] poly_result;
    wire poly_done;
    wire poly_start = state == Transform || state == InitialProduct || state == AddProduct;
    wire [1:0] poly_op = state == InitialProduct ? 2 : state == AddProduct ? 3 :
                         bank == 7 ? 1 : 0;
    logic [10:0] addr;
    logic [22:0] data;
    wire write = erasing || (state == Unpack && bits >= width) || state == ClearC ||
                 state == Swap || state == Sign;
    always_comb begin
        addr = {bank,idx};
        data = decoding_t ? {buffer[9:0],13'b0} : z;
        case (state)
            Erase: begin addr = pos[10:0]; data = 0; end
            ClearC: begin addr = {3'd5,idx}; data = 0; end
            Draw: addr = {3'd5,squeezed};
            Swap: begin addr = {3'd5,idx}; data = poly_result; end
            Sign: begin addr = {3'd5,pick}; data = signs[0] ? 23'd8380416 : 1; end
            InitialProduct: addr = {3'd6,idx};
            AddProduct: begin addr = {col,idx}; data = buffer[22:0]; end
            ReadW: addr = {3'd7,idx};
            default: ;
        endcase
    end
    quarc_mldsa_poly poly (.clk, .rst_n(live && !erasing), .start(poly_start), .op(poly_op),
        .addr, .we(write), .data, .result(poly_result), .done(poly_done));

    wire [7:0] end_hint = hints[6'd55+{3'b0,row}];
    wire hinted = {2'b0,hint} < end_hint && hints[hint] == idx;
    wire [3:0] nibble = !hinted ? high[3:0] :
                         residue > 261887 ? high[3:0]+4'd1 : high[3:0]-4'd1;
    always_ff @(posedge clk) begin
        if (erasing) begin
            packed_input[pos] <= 0;
            if (pos < 768) w1[pos[9:0]] <= 0;
            packed_q <= 0;
            w_q <= 0;
        end
        if (transfer && (state == Pk || state == Sig) && pos < 5200)
            packed_input[pos] <= octet;
        if (state == Decode) packed_q <= packed_input[source];
        if (state == FetchW) w_q <= w1[pos[9:0]];
        if (state == RoundW && residue < 523776 && idx[0])
            w1[{row,idx[7:1]}] <= {nibble,low_nibble};
    end

    always_ff @(posedge clk) begin
        if (!live) begin
            if (ScrubWorkspace) begin state <= Erase; pos <= 0; end
            else state <= Idle;
        end
        else if (transfer && last != (remaining == 1)) state <= Reject;
        else begin
            if (transfer) remaining <= remaining-1'b1;
            case (state)
                Idle: if (start) begin
                    remaining <= 33'd5261 + {25'b0,context_bytes} + {1'b0,message_bytes};
                    ctx <= context_bytes;
                    pos <= 0;
                    state <= Pk;
                end
                Pk: if (transfer) begin
                    if (pos < 32) rho[pos[4:0]] <= octet;
                    pos <= pos+1'b1;
                    if (pos == 1951) begin pos <= 0; state <= ClosePk; end
                end
                ClosePk: if (absorb_ready) state <= GetTr;
                GetTr, GetMu: if (output_valid) begin
                    digest[pos[5:0]] <= squeezed;
                    pos <= pos+1'b1;
                    if (pos == 63) begin
                        pos <= 0;
                        if (state == GetTr) state <= NewMu;
                        else begin
                            bank <= 0;
                            source <= 2000;
                            bits <= 0;
                            buffer <= 0;
                            idx <= 0;
                            state <= Decode;
                        end
                    end
                end
                NewMu: state <= Prefix;
                Prefix: if (absorb_ready) begin
                    pos <= pos+1'b1;
                    if (pos == 65) begin pos <= 1952; state <= Sig; end
                end
                Sig: if (transfer) begin
                    if (pos < 2000) challenge[pos-1952] <= octet;
                    if (pos >= 5200) hints[pos-5200] <= octet;
                    pos <= pos+1'b1;
                    if (pos == 5260) begin
                        pos <= 0;
                        if (last) state <= CloseMu;
                        else state <= Message;
                    end
                end
                Message: if (transfer && last) state <= CloseMu;
                CloseMu: if (absorb_ready) state <= GetMu;
                // Both 20-bit z and 10-bit t1 use little-endian bit packing.
                Decode: state <= Unpack;
                Unpack: if (bits < width) begin
                    buffer <= buffer | ({20'b0,packed_q} << bits);
                    source <= source+1'b1;
                    bits <= bits+8;
                    state <= Decode;
                end else if (!decoding_t && bad_z) state <= Reject;
                else begin
                    buffer <= buffer >> width;
                    bits <= bits-width;
                    idx <= idx+1'b1;
                    if (&idx) state <= Transform;
                end
                Transform: state <= WaitTransform;
                WaitTransform: if (poly_done) begin
                    idx <= 0;
                    case (bank)
                        4: begin bank <= 5; state <= ClearC; end
                        5: begin row <= 0; hint <= 0; state <= BeginRow; end
                        6: state <= InitialProduct;
                        7: state <= ReadW;
                        default: begin bank <= bank+1'b1; state <= Decode; end
                    endcase
                end
                ClearC: begin
                    idx <= idx+1'b1;
                    if (&idx) begin pos <= 0; state <= NewC; end
                end
                NewC: state <= FeedC;
                FeedC: if (absorb_ready) begin
                    pos <= pos+1'b1;
                    if (pos == 47) begin pos <= 0; state <= EndC; end
                end
                EndC: if (absorb_ready) state <= Signs;
                Signs: if (output_valid) begin
                    signs <= {squeezed,signs[63:8]};
                    pos <= pos+1'b1;
                    if (pos == 7) begin idx <= 207; state <= Draw; end
                end
                Draw: if (output_valid && squeezed <= idx) begin pick <= squeezed; state <= Swap; end
                Swap: state <= Sign;
                Sign: begin
                    signs <= signs >> 1;
                    idx <= idx+1'b1;
                    if (&idx) state <= Transform;
                    else state <= Draw;
                end
                BeginRow: begin
                    bank <= 6;
                    source <= 13'd32 + {2'b0,row,8'b0} + {4'b0,row,6'b0};
                    idx <= 0;
                    bits <= 0;
                    buffer <= 0;
                    if (end_hint > 55 || end_hint < {2'b0,hint}) state <= Reject;
                    else state <= Decode;
                end
                InitialProduct: state <= WaitInitial;
                WaitInitial: if (poly_done) begin
                    idx <= idx+1'b1;
                    if (&idx) begin col <= 0; state <= NewMatrix; end
                    else state <= InitialProduct;
                end
                NewMatrix: begin pos <= 0; state <= FeedMatrix; end
                FeedMatrix: if (absorb_ready) begin
                    pos <= pos+1'b1;
                    if (pos == 33) state <= EndMatrix;
                end
                EndMatrix: if (absorb_ready) begin bits <= 0; state <= Sample; end
                Sample: if (output_valid) begin
                    buffer <= {4'b0,squeezed,buffer[23:8]};
                    if (bits == 2) begin
                        bits <= 0;
                        if ({squeezed[6:0],buffer[23:8]} < 23'd8380417) state <= AddProduct;
                    end else bits <= bits+1'b1;
                end
                AddProduct: state <= WaitAdd;
                WaitAdd: if (poly_done) begin
                    idx <= idx+1'b1;
                    if (!(&idx)) state <= Sample;
                    else if (col == 4) begin bank <= 7; state <= Transform; end
                    else begin col <= col+1'b1; state <= NewMatrix; end
                end
                ReadW: state <= LoadW;
                LoadW: begin
                    residue <= {1'b0,poly_result}+24'd261887;
                    high <= 0;
                    state <= RoundW;
                end
                // Decompose with alpha = 523776. High part 16 wraps to zero.
                RoundW: if (residue >= 523776) begin
                    residue <= residue-523776;
                    high <= high+1'b1;
                end else begin
                    low_nibble <= nibble;
                    if (hinted) hint <= hint+1'b1;
                    idx <= idx+1'b1;
                    if (&idx) state <= RowEnd;
                    else state <= ReadW;
                end
                // Walking coefficients in order consumes each hint at most
                // once. Duplicates or descending entries leave a remainder.
                RowEnd: if ({2'b0,hint} != end_hint) state <= Reject;
                else if (row == 5) state <= Padding;
                else begin row <= row+1'b1; state <= BeginRow; end
                Padding: if (hint == 55) begin pos <= 0; state <= NewHash; end
                else if (hints[hint] != 0) state <= Reject;
                else hint <= hint+1'b1;
                NewHash: state <= FeedMu;
                FeedMu: if (absorb_ready) begin
                    pos <= pos+1'b1;
                    if (pos == 63) begin pos <= 0; state <= FetchW; end
                end
                FetchW: state <= FeedW;
                FeedW: if (absorb_ready) begin
                    pos <= pos+1'b1;
                    if (pos == 767) begin pos <= 0; state <= EndHash; end
                    else state <= FetchW;
                end
                EndHash: if (absorb_ready) begin mismatch <= 0; state <= Compare; end
                Compare: if (output_valid) begin
                    mismatch <= mismatch || squeezed != challenge[pos[5:0]];
                    pos <= pos+1'b1;
                    if (pos == 47) begin
                        if (!mismatch && squeezed == challenge[47]) state <= Accept;
                        else state <= Reject;
                    end
                end
                Accept, Reject: begin
                    if (ScrubWorkspace) begin state <= Erase; pos <= 0; end
                    else state <= Idle;
                end
                Erase: begin
                    if (pos < 32) rho[pos[4:0]] <= 0;
                    if (pos < 48) challenge[pos[5:0]] <= 0;
                    if (pos < 61) hints[pos[5:0]] <= 0;
                    if (pos < 64) digest[pos[5:0]] <= 0;
                    buffer <= 0; signs <= 0; residue <= 0; high <= 0;
                    low_nibble <= 0; pick <= 0; hint <= 0; mismatch <= 0;
                    pos <= pos+1'b1;
                    if (pos == 5199) state <= Idle;
                end
                default: state <= Reject;
            endcase
        end
    end
endmodule
`default_nettype wire
