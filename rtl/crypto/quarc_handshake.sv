// SPDX-License-Identifier: CERN-OHL-P-2.0
// Evaluation profile only. Private ports connect directly to quarc_session_packets.
// The trusted decapsulation service supplies a matching binding and result.
`timescale 1ns/1ps
`default_nettype none
module quarc_handshake #(parameter logic [63:0] Profile = "QuarcH01") (
`ifdef QUARC_CHANNEL_SHARED
    output wire proof_use, verify_start, verify_valid, verify_last,
    output wire [7:0] verify_byte,
    input wire proof_idle, verify_ready, proof_done, proof_ok,
    input wire [255:0] proof_id,
`endif
`ifdef QUARC_CHANNEL_SHARED
    output wire sha_active, sha_start, sha_first,
    output wire [511:0] sha_block,
    input wire sha_done,
    input wire [255:0] sha_digest,
`endif
    output wire exchange_clean,
    input wire clk, por_n, rst_n, grant, close_session,
    input wire start, fresh_scalar, kem_result,
    input wire [255:0] scalar, peer, pinned_signer, kem_binding, share0, share1,
    output wire ready, exhausted, error,
    output wire challenge_valid,
    output wire [63:0] challenge_id,
    output wire [255:0] public_key,
    input wire proof_valid,
    input wire [7:0] proof_byte,
    output wire proof_ready,
    input wire open_ready,
    output wire open_session, authenticated, kem_valid, x_valid,
    output wire [255:0] session0, session1, shared, transcript
);
    typedef enum logic [3:0] {Idle, PublicStart, PublicWait, HashStart, HashWait,
        VerifyStart, VerifyWait, AgreeStart, AgreeWait, Failed} phase_t;
    phase_t phase;
    logic [63:0] serial;
    logic [255:0] secret, remote, pin, binding, local_key, k0, k1, context_hash;
    logic [1:0] chunk;
    logic [12:0] pos;
    wire live = por_n && rst_n && grant && !close_session;
    wire x_ready, x_done, x_error, verify_idle, verified, verify_done, byte_ready;
    wire [255:0] x_public, x_secret, signer;
    assign exhausted = &serial;
    assign ready = live && phase == Idle && open_ready && x_ready && verify_idle && !exhausted;
    wire accept = ready && start && fresh_scalar && kem_result && |pinned_signer;
    assign error = live && phase == Failed;
    assign challenge_valid = live && phase == VerifyWait;
    assign challenge_id = challenge_valid ? serial : 0;
    assign public_key = challenge_valid ? local_key : 0;
    always_ff @(posedge clk) begin
        if (!por_n) serial <= 0;
        else if (accept) serial <= serial + 1'b1;
    end

    wire x_clean;
    assign exchange_clean = phase == Idle && x_clean;
    quarc_x25519 agreement (
        .x_clean,
        .clk, .rst_n(por_n && rst_n), .grant(live), .abort_op(1'b0),
        .start(phase == PublicStart || phase == AgreeStart), .public_op(phase == PublicStart),
        .scalar(secret), .peer(remote), .ready(x_ready), .done(x_done), .error(x_error),
        .public_key(x_public), .shared(x_secret)
    );
    function automatic [255:0] bytes_be(input [255:0] value);
        for (int i=0;i<32;i++) bytes_be[255-8*i-:8] = value[8*i+:8];
    endfunction
    // SHA-256 over 144 bytes in wire order. The peer never supplies the digest.
    logic [511:0] block_in;
    wire [255:0] device_bytes = bytes_be(local_key);
    wire [255:0] peer_bytes = bytes_be(remote);
    always_comb case (chunk)
        0: block_in = {Profile,serial,pin,binding[255:128]};
        1: block_in = {binding[127:0],device_bytes,peer_bytes[255:128]};
        default: block_in = {peer_bytes[127:0],8'h80,312'b0,64'd1152};
    endcase
    wire hash_done;
    wire [255:0] digest;
`ifdef QUARC_CHANNEL_SHARED
    assign sha_active = phase == HashStart || phase == HashWait;
    assign sha_start = phase == HashStart;
    assign sha_first = chunk == 0;
    assign sha_block = block_in;
    assign hash_done = sha_done;
    assign digest = sha_digest;
`else
    quarc_sha256_block hash (
        .clk, .rst_n(live), .start(phase == HashStart), .first(chunk == 0),
        .load(1'b0), .block_in, .done(hash_done), .digest
    );
`endif

    // Accept only pk || signature from the peer. Append the digest locally.
    localparam logic [12:0] ProofBytes = 1952 + 3309;
    wire external_byte = pos < ProofBytes;
    assign proof_ready = challenge_valid && external_byte && byte_ready;
    wire valid = challenge_valid && (!external_byte || proof_valid);
    wire [4:0] offset = pos[4:0] - ProofBytes[4:0];
    wire [7:0] octet = external_byte ? proof_byte : context_hash[255-8*offset-:8];
`ifdef QUARC_CHANNEL_SHARED
    // Registered ownership breaks the signer alarm path. Data and start still
    // drop immediately on cancellation, ownership clears on the same edge.
    assign proof_use = phase == VerifyStart || phase == VerifyWait;
    assign verify_start = live && phase == VerifyStart;
    assign verify_valid = valid;
    assign verify_last = pos == ProofBytes + 13'd31;
    assign verify_byte = valid ? octet : 0;
    assign verify_idle = proof_idle;
    assign byte_ready = verify_ready;
    assign verify_done = proof_done;
    assign verified = proof_ok;
    assign signer = proof_id;
`else
    quarc_mldsa_verify verifier (
        .clk, .rst_n(live), .start(phase == VerifyStart), .abort_i(1'b0),
        .message_bytes(32'd32), .context_bytes(8'd0), .valid, .last(pos == ProofBytes + 13'd31),
        .octet, .ready(byte_ready), .idle(verify_idle), .done(verify_done),
        .verified, .signer_o(signer)
    );

`endif
    // Consume the private result directly on the agreement completion edge.
    assign open_session = live && phase == AgreeWait && x_done && open_ready;
    assign authenticated = open_session;
    assign kem_valid = open_session;
    assign x_valid = open_session;
    assign session0 = open_session ? k0 : 0;
    assign session1 = open_session ? k1 : 0;
    assign shared = open_session ? x_secret : 0;
    assign transcript = open_session ? context_hash : 0;

    always_ff @(posedge clk) begin
        if (!live || phase == Failed || (phase == AgreeWait && (x_done || x_error))) begin
            if (live && phase == AgreeWait && !open_session) phase <= Failed;
            else phase <= Idle;
            {secret,remote,pin,binding,local_key,k0,k1,context_hash} <= 0;
            chunk <= 0;
            pos <= 0;
        end else case (phase)
            Idle: if (start && ready) begin
                if (!accept) phase <= Failed;
                else begin
                    secret <= scalar;
                    remote <= peer;
                    pin <= pinned_signer;
                    binding <= kem_binding;
                    k0 <= share0;
                    k1 <= share1;
                    phase <= PublicStart;
                end
            end
            PublicStart: phase <= PublicWait;
            PublicWait: begin
                if (x_error) phase <= Failed;
                else if (x_done) begin local_key <= x_public; phase <= HashStart; end
            end
            HashStart: phase <= HashWait;
            HashWait: if (hash_done) begin
                if (chunk == 2) begin context_hash <= digest; phase <= VerifyStart; end
                else begin chunk <= chunk + 1'b1; phase <= HashStart; end
            end
            VerifyStart: phase <= VerifyWait;
            VerifyWait: begin
                if (valid && byte_ready) pos <= pos + 1'b1;
                if (verify_done) begin
                    if (verified && signer == pin) phase <= AgreeStart;
                    else phase <= Failed;
                end
            end
            AgreeStart: begin phase <= AgreeWait; secret <= 0; end
            AgreeWait: ;
            default: phase <= Failed;
        endcase
    end

`ifdef FORMAL
    logic past_valid = 0;
    logic approved;
    always_ff @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!por_n);
        if (!live || phase == Idle || phase == Failed) approved <= 0;
        else if (phase == VerifyWait && verify_done)
            approved <= verified && signer == pin;
        if (past_valid) begin
            if (phase == AgreeStart || phase == AgreeWait) assert(approved);
            if (open_session) assert(live && approved && x_done && open_ready);
            else assert({session0,session1,shared,transcript} == 0);
            if (!live) assert(!proof_ready && !open_session && !challenge_valid);
            if (!$past(live)) assert(phase == Idle && {secret,k0,k1} == 0);
            if (!$past(por_n)) assert(serial == 0);
            else if ($past(accept)) assert(serial > $past(serial));
            else assert(serial == $past(serial));
            if (phase == PublicStart)
                assert($past(ready && start && fresh_scalar && kem_result && |pinned_signer));
            if (phase == AgreeStart)
                assert($past(phase == VerifyWait && verify_done && verified && signer == pin));
        end
    end
`endif
endmodule
`default_nettype wire
