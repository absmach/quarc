// SPDX-License-Identifier: CERN-OHL-P-2.0
// Private ML-DSA-65 evaluation profile. Pure messages with empty context.
// Only the internal signing datapath can address the expanded key.
`timescale 1ns/1ps
`default_nettype none
module quarc_mldsa_sign (
    input wire clk, rst_n, wipe_i, random_fail,
    input wire random_valid,
    input wire [31:0] random_word,
    output wire random_ready,
    input wire generate_i, sign_i,
    output wire generate_ready, sign_ready, key_valid, fault,
    input wire [10:0] public_addr,
    output wire [7:0] public_byte,
    input wire [31:0] message_bytes,
    input wire [7:0] message_byte,
    input wire message_valid, message_last,
    output wire message_ready,
    output wire [7:0] signature_byte,
    output wire signature_valid, signature_last,
    input wire signature_ready
);
    quarc_mldsa_sign_core impl (.public_id(), .xof_request(), .xof_response(10'b0), .*);
endmodule

// Internal client. The private byte channel must stay inside the service.
module quarc_mldsa_sign_core #(parameter bit ExternalXof = 0) (
    input wire clk, rst_n, wipe_i, random_fail,
    input wire random_valid,
    input wire [31:0] random_word,
    output wire random_ready,
    input wire generate_i, sign_i,
    output wire generate_ready, sign_ready, key_valid, fault,
    input wire [10:0] public_addr,
    output wire [7:0] public_byte,
    input wire [31:0] message_bytes,
    input wire [7:0] message_byte,
    input wire message_valid, message_last,
    output wire message_ready,
    output wire [7:0] signature_byte,
    output wire signature_valid, signature_last,
    input wire signature_ready,
    output wire [255:0] public_id,
    output wire [12:0] xof_request,
    input wire [9:0] xof_response
);
    typedef enum logic [5:0] {Erase, Idle, Random,
        Init, Feed, Message, Close, Digest, MaskBytes, MaskWrite, Transform,
        WaitTransform, ZeroRow, Sample, Multiply, WaitMultiply, ReadW, SaveW,
        ReadHigh, SaveHigh, FeedHigh, ClearC, Signs, Draw, Swap, SetSign,
        Secret, SecretRead, SecretGet, ReadResult, Calculate, PackZ, EndPoly,
        Check, ClearHints, Scrub, Fetch, Send, Halt} phase_t;
    typedef enum logic [2:0] {Mu, Prime, Mask, Matrix, Commitment, Ball} job_t;
    typedef enum logic [1:0] {S1, S2, T0} part_t;
    phase_t phase;
    job_t job;
    part_t part;
    logic [31:0] remaining;
    logic [11:0] pos, source, z_addr;
    logic [15:0] nonce;
    logic [7:0] idx, pick;
    logic [2:0] row, col, bank;
    logic [5:0] hints;
    logic [4:0] bits;
    logic [27:0] buffer;
    logic [63:0] signs;
    logic [255:0] rnd;
    logic [511:0] mu, prime;
    logic [7:0] sig_q;
    logic [7:0] high_pair;
    logic rejected;
    wire live = rst_n && !wipe_i && !random_fail;
    wire clearing = phase == Erase || phase == Scrub || phase == Halt;
    wire kg_idle, kg_request;
    wire [7:0] sk;
    assign fault = random_fail || phase == Halt;
    assign generate_ready = live && phase == Idle && kg_idle;
    assign sign_ready = live && phase == Idle && key_valid;
    assign random_ready = live && (kg_request || phase == Random);
    // The slot already holds rho, K and tr at byte offsets 0, 32 and 64.
    // Read the first byte in Init. Reissue the current address on stalls
    // because the slot clears its output when no read is requested.
    wire ready, valid;
    wire [11:0] offset = phase == Init ? 0 : pos + {11'b0,ready};
    wire [11:0] header_addr = job == Mu ? {6'd1,offset[5:0]} :
                               {6'd0,job == Prime,offset[4:0]};
    wire header_read = (job == Mu || job == Prime || job == Matrix) &&
                       (phase == Init || phase == Feed) && offset < (job == Mu ? 64 : 32);
    wire [12:0] kg_xof;
    quarc_mldsa_keygen_core #(.ExternalXof(ExternalXof)) slot (
        .xof_request(kg_xof), .xof_response(!key_valid ? xof_response : 10'b0),
        .clk, .rst_n, .wipe_i(wipe_i || phase == Halt),
        .random_fail, .random_valid, .random_word, .random_ready(kg_request),
        .start(generate_i && generate_ready), .idle(kg_idle), .key_valid,
        .public_addr, .public_byte, .public_id, .signer_byte(sk), .signer_addr(header_read ? header_addr : source),
        .signer_read(header_read || phase == SecretRead));

    // The XOF absorbs one domain-specific prefix per job.
    wire [7:0] octet;
    wire [15:0] counter = nonce + {13'b0,col};
    logic [7:0] prefix;
    logic [11:0] last_pos;
    always_comb begin
        case (job)
            Mu: begin
                prefix = pos < 64 ? sk : 0;
                last_pos = 65;
            end
            Prime: begin
                prefix = pos < 32 ? sk :
                         pos < 64 ? rnd[pos[4:0]*8+:8] : mu[pos[5:0]*8+:8];
                last_pos = 127;
            end
            Mask: begin
                prefix = pos < 64 ? prime[pos[5:0]*8+:8] :
                         pos == 64 ? counter[7:0] : counter[15:8];
                last_pos = 65;
            end
            Matrix: begin
                prefix = pos < 32 ? sk :
                         pos == 32 ? {5'b0,col} : {5'b0,row};
                last_pos = 33;
            end
            Commitment: begin prefix = mu[pos[5:0]*8+:8]; last_pos = 63; end
            default: begin prefix = sig_q; last_pos = 47; end
        endcase
    end
    assign message_ready = live && phase == Message && ready;
    wire absorb = phase == Feed || phase == FeedHigh || (phase == Message && message_valid);
    wire take = phase == Digest || phase == Sample || phase == MaskBytes ||
                phase == Signs || phase == Draw;
    if (ExternalXof) begin : external_engine
        assign xof_request = !key_valid ? kg_xof : {clearing || phase == Init,job == Matrix,absorb,phase == Close,take,
                            phase == Message ? message_byte : phase == FeedHigh ? high_pair : prefix};
        assign {ready,valid,octet} = key_valid ? xof_response : 0;
    end else begin : local_engine
        assign xof_request = 0;
        quarc_mldsa_xof xof (.clk, .rst_n(live), .clear(clearing || phase == Init),
            .shake128(job == Matrix), .absorb, .finish(phase == Close), .take,
            .octet(phase == Message ? message_byte : phase == FeedHigh ? high_pair : prefix),
            .ready, .valid, .out(octet));
    end

    function automatic [22:0] subq(input [22:0] a,b);
        logic [23:0] d;
        d = {1'b0,a}-{1'b0,b};
        if (d[23]) d = d+24'd8380417;
        subq = d[22:0];
    endfunction
    function automatic [22:0] addq(input [22:0] a,b);
        logic [23:0] s;
        s = {1'b0,a}+{1'b0,b};
        if (s >= 8380417) s = s-24'd8380417;
        addq = s[22:0];
    endfunction
    function automatic [3:0] highbits(input [22:0] a);
        // Divide by 2^19-512. The initial quotient is at most one low.
        logic [23:0] rounded;
        logic [19:0] rest;
        rounded = {1'b0,a}+24'd261887;
        rest = {1'b0,rounded[18:0]}+{6'b0,rounded[23:19],9'b0};
        highbits = rounded[22:19]+{3'b0,rest >= 523776};
    endfunction
    function automatic outside_norm(input [22:0] a, limit);
        outside_norm = a >= limit && a <= 23'd8380417-limit;
    endfunction

    // Banks 0..4 hold transformed masks, 5 the challenge, 6 one secret
    // polynomial. Op 2 supplies -c*s or -c*t0 in accumulator bank 7.
    wire [22:0] result;
    wire poly_done;
    wire [4:0] width = part == T0 ? 13 : 4;
    wire [22:0] y = subq(23'd524288,{3'b0,buffer[19:0]});
    wire [22:0] secret = part == T0 ? subq(23'd4096,{10'b0,buffer[12:0]}) :
                          subq(23'd4,{19'b0,buffer[3:0]});
    wire write_secret = phase == Secret && bits >= width;
    wire poly_we = clearing || phase == MaskWrite || phase == ZeroRow ||
                   phase == ClearC || phase == Swap || phase == SetSign || write_secret;
    logic [10:0] addr;
    logic [22:0] data;
    always_comb begin
        addr = {bank,idx};
        data = 0;
        case (phase)
            Erase, Scrub, Halt: addr = pos[10:0];
            MaskWrite: begin addr = {col,idx}; data = y; end
            ZeroRow, ReadW, ReadResult: addr = {3'd7,idx};
            Multiply: begin
                if (job == Matrix) begin addr = {col,idx}; data = buffer[22:0]; end
                else addr = {3'd6,idx};
            end
            ClearC: addr = {3'd5,idx};
            Draw: addr = {3'd5,octet};
            Swap: begin addr = {3'd5,idx}; data = result; end
            SetSign: begin addr = {3'd5,pick}; data = signs[0] ? 23'd8380416 : 1; end
            Secret: begin addr = {3'd6,idx}; data = secret; end
            default: ;
        endcase
    end
    quarc_mldsa_poly poly (.clk, .rst_n(live && !clearing),
        .start(phase == Transform || phase == Multiply),
        .op(phase == Multiply ? (job == Matrix ? 2'd3 : 2'd2) : bank == 7 ? 2'd1 : 2'd0),
        .addr, .we(poly_we), .data, .result, .done(poly_done));

    logic [22:0] workspace [0:4095], saved;
    wire [11:0] slot_addr = {1'b1,row,idx};
    wire [11:0] work_addr = clearing ? pos : phase == MaskWrite ? {1'b0,col,idx} :
                             phase == ReadResult && part == S1 ? {1'b0,row,idx} : slot_addr;
    wire [22:0] difference = subq(saved,result);
    wire [22:0] adjusted = addq(saved,result);
    // T0 reads the adjusted coefficient stored by S2. Check its low
    // part here so the modular addition ends at the workspace RAM.
    wire [3:0] coarse = highbits(saved);
    wire [22:0] base = {coarse,19'b0}-{10'b0,coarse,9'b0};
    wire [22:0] low = subq(saved,base);
    wire [22:0] encoded = subq(23'd524288,difference);
    wire hint = coarse != highbits(difference);
    always_ff @(posedge clk) begin
        if (clearing || phase == MaskWrite || phase == SaveW ||
            (phase == Calculate && part == S2))
            workspace[work_addr] <= clearing ? 0 : phase == MaskWrite ? y :
                                    phase == SaveW ? result : adjusted;
        if (clearing) saved <= 0;
        else if (phase == ReadResult || phase == ReadHigh) saved <= workspace[work_addr];
    end

    // Quarantine partial and rejected signatures until all checks pass.
    logic [7:0] signature [0:3308];
    // The first 48 signature bytes already hold the challenge. Prime
    // the synchronous read in Init and advance only on an accepted byte.
    wire first_c = job == Ball && phase == Init;
    wire next_c = job == Ball && phase == Feed && ready && pos < 47;
    wire [11:0] read_addr = first_c ? 12'd0 : next_c ? pos+1'b1 : pos;
    wire write_c = phase == Digest && job == Commitment && valid;
    wire write_z = phase == PackZ && bits >= 8;
    wire write_hint = phase == Calculate && part == T0 && hint && hints < 55;
    wire write_end = phase == EndPoly && part == T0;
    wire [11:0] sig_addr = write_z ? z_addr : write_hint ? 12'd3248+{6'b0,hints} :
                           write_end ? 12'd3303+{9'b0,row} : pos;
    always_ff @(posedge clk) begin
        if ((phase == Erase && pos < 3309) || phase == ClearHints ||
            write_c || write_z || write_hint || write_end)
            signature[sig_addr] <= write_c ? octet : write_z ? buffer[7:0] :
                                   write_hint ? idx : write_end ? {2'b0,hints} : 0;
        if (!live || clearing) sig_q <= 0;
        else if (phase == Fetch || first_c || next_c) sig_q <= signature[read_addr];
    end
    assign signature_valid = live && key_valid && phase == Send;
    assign signature_last = signature_valid && pos == 3308;
    assign signature_byte = signature_valid ? sig_q : 0;

    always_ff @(posedge clk) begin
        if (!live || clearing) begin
            rnd <= 0; mu <= 0; prime <= 0;
            buffer <= 0; high_pair <= 0; signs <= 0;
            pick <= 0; hints <= 0; nonce <= 0; rejected <= 0;
        end
        if (!live) begin phase <= Erase; pos <= 0; end
        else case (phase)
            Erase, Scrub: begin
                pos <= pos+1'b1;
                if (&pos) begin
                    if (phase == Erase) phase <= Idle;
                    else phase <= Fetch;
                end
            end
            Idle: if (sign_i && sign_ready) begin
                remaining <= message_bytes;
                pos <= 0;
                phase <= Random;
            end
            Random: if (random_valid) begin
                rnd <= {random_word,rnd[255:32]};
                pos <= pos+1'b1;
                if (pos == 7) begin job <= Mu; phase <= Init; end
            end
            Init: begin pos <= 0; phase <= Feed; end
            Feed: if (ready) begin
                pos <= pos+1'b1;
                if (pos == last_pos) begin
                    if (job == Mu && remaining != 0) phase <= Message;
                    else if (job == Commitment) begin row <= 0; idx <= 0; phase <= ReadHigh; end
                    else phase <= Close;
                end
            end
            Message: if (message_ready && message_valid) begin
                remaining <= remaining-1'b1;
                if (message_last != (remaining == 1)) phase <= Halt;
                else if (remaining == 1) phase <= Close;
            end
            Close: if (ready) begin
                pos <= 0; bits <= 0; buffer <= 0; idx <= 0;
                case (job)
                    Mask: phase <= MaskBytes;
                    Matrix: phase <= Sample;
                    Ball: phase <= Signs;
                    default: phase <= Digest;
                endcase
            end
            Digest: if (valid) begin
                pos <= pos+1'b1;
                case (job)
                    Mu: begin
                        mu <= {octet,mu[511:8]};
                        if (pos == 63) begin job <= Prime; phase <= Init; end
                    end
                    Prime: begin
                        prime <= {octet,prime[511:8]};
                        if (pos == 63) begin
                            rnd <= 0;
                            nonce <= 0; pos <= 3248; phase <= ClearHints;
                        end
                    end
                    default: if (pos == 47) phase <= ClearC;
                endcase
            end
            ClearHints: begin
                pos <= pos+1'b1;
                if (pos == 3308) begin
                    hints <= 0; rejected <= 0; z_addr <= 48;
                    row <= 0; col <= 0; job <= Mask; phase <= Init;
                end
            end
            MaskBytes: if (valid) begin
                buffer <= buffer | ({20'b0,octet} << bits);
                bits <= bits+8;
                if (bits >= 12) phase <= MaskWrite;
            end
            MaskWrite: begin
                buffer <= buffer >> 20; bits <= bits-20; idx <= idx+1'b1;
                if (&idx) begin bank <= col; phase <= Transform; end
                else phase <= MaskBytes;
            end
            Transform: phase <= WaitTransform;
            WaitTransform: if (poly_done) begin
                idx <= 0;
                case (bank)
                    5: begin
                        part <= S1; row <= 0; source <= 128;
                        bits <= 0; buffer <= 0; phase <= Secret;
                    end
                    6: phase <= Multiply;
                    7: if (job == Matrix) phase <= ReadW; else phase <= ReadResult;
                    default: if (col == 4) begin col <= 0; job <= Matrix; phase <= ZeroRow; end
                             else begin col <= col+1'b1; phase <= Init; end
                endcase
            end
            ZeroRow: begin
                idx <= idx+1'b1;
                if (&idx) phase <= Init;
            end
            Sample: if (valid) begin
                buffer <= {4'b0,octet,buffer[23:8]};
                if (bits == 2) begin
                    bits <= 0;
                    if ({octet[6:0],buffer[23:8]} < 8380417) phase <= Multiply;
                end else bits <= bits+1'b1;
            end
            Multiply: phase <= WaitMultiply;
            WaitMultiply: if (poly_done) begin
                idx <= idx+1'b1;
                if (&idx) begin
                    if (job == Matrix && col != 4) begin col <= col+1'b1; phase <= Init; end
                    else begin bank <= 7; phase <= Transform; end
                end else if (job == Matrix) phase <= Sample;
                else phase <= Multiply;
            end
            ReadW: phase <= SaveW;
            SaveW: begin
                idx <= idx+1'b1;
                if (&idx) begin
                    if (row == 5) begin job <= Commitment; phase <= Init; end
                    else begin col <= 0; row <= row+1'b1; phase <= ZeroRow; end
                end else phase <= ReadW;
            end
            ReadHigh: phase <= SaveHigh;
            SaveHigh: begin
                high_pair <= {coarse,high_pair[7:4]};
                idx <= idx+1'b1;
                if (idx[0]) phase <= FeedHigh;
                else phase <= ReadHigh;
            end
            FeedHigh: if (ready) begin
                phase <= ReadHigh;
                if (idx == 0) begin
                    if (row == 5) phase <= Close;
                    else row <= row+1'b1;
                end
            end
            ClearC: begin
                idx <= idx+1'b1;
                if (&idx) begin job <= Ball; phase <= Init; end
            end
            Signs: if (valid) begin
                signs <= {octet,signs[63:8]};
                pos <= pos+1'b1;
                if (pos == 7) begin idx <= 207; phase <= Draw; end
            end
            Draw: if (valid && octet <= idx) begin pick <= octet; phase <= Swap; end
            Swap: phase <= SetSign;
            SetSign: begin
                signs <= signs >> 1;
                idx <= idx+1'b1;
                if (&idx) begin bank <= 5; phase <= Transform; end
                else phase <= Draw;
            end
            Secret: if (bits < width) phase <= SecretRead;
            else begin
                buffer <= buffer >> width; bits <= bits-width;
                idx <= idx+1'b1;
                if (&idx) begin bank <= 6; phase <= Transform; end
            end
            SecretRead: phase <= SecretGet;
            SecretGet: begin
                source <= source+1'b1;
                buffer <= buffer | ({20'b0,sk} << bits);
                bits <= bits+8;
                phase <= Secret;
            end
            ReadResult: phase <= Calculate;
            Calculate: begin
                case (part)
                    S1: begin
                        if (outside_norm(difference,23'd524092)) rejected <= 1;
                        // PackZ drains whole bytes, leaving zero or four bits.
                        buffer <= buffer | ({8'b0,encoded[19:0]} << {bits[2],2'b0});
                        bits <= bits+20; phase <= PackZ;
                    end
                    S2: ; // Store adjusted in workspace for the T0 pass.
                    T0: begin
                        if (outside_norm(low,23'd261692) ||
                            outside_norm(result,23'd261888)) rejected <= 1;
                        if (hint) begin
                            if (hints == 55) rejected <= 1;
                            else hints <= hints+1'b1;
                        end
                    end
                    default: rejected <= 1;
                endcase
                if (part != S1) begin
                    idx <= idx+1'b1;
                    if (&idx) phase <= EndPoly; else phase <= ReadResult;
                end
            end
            PackZ: if (bits >= 8) begin
                bits <= bits-8; buffer <= buffer >> 8; z_addr <= z_addr+1'b1;
            end else begin
                idx <= idx+1'b1;
                if (&idx) phase <= EndPoly; else phase <= ReadResult;
            end
            EndPoly: begin
                phase <= Secret;
                row <= row+1'b1;
                if (part == S1 && row == 4) begin row <= 0; part <= S2; end
                else if (part == S2 && row == 5) begin row <= 0; part <= T0; end
                else if (part == T0 && row == 5) phase <= Check;
            end
            Check: if (source != 4032 || z_addr != 3248) phase <= Halt;
            else if (!rejected) begin pos <= 0; phase <= Scrub; end
            else if (nonce >= 65530) phase <= Halt;
            else begin nonce <= nonce+5; pos <= 3248; phase <= ClearHints; end
            Fetch: phase <= Send;
            Send: if (signature_ready) begin
                pos <= pos+1'b1;
                if (signature_last) begin pos <= 0; phase <= Erase; end
                else phase <= Fetch;
            end
            Halt: begin pos <= 0; phase <= Erase; end
            default: phase <= Halt;
        endcase
    end
endmodule
`default_nettype wire
