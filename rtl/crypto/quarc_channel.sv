// SPDX-License-Identifier: CERN-OHL-P-2.0
// QuarcH02 evaluation core. KEM, identity and entropy ports are private.
`timescale 1ns/1ps
`default_nettype none
module quarc_channel #(
    parameter integer BlockBits = 8, TimeoutBits = 26, PacketTimeoutBits = TimeoutBits
) (
    output wire exchange_clean, slot_clean, gcm_clean,
    input wire wipe_i,
    input wire clk, por_n, rst_n, grant, close_session, begin_exchange,
    input wire [255:0] pinned_signer, device_id, peer,
    output wire available, failed, connected,
    input wire raw_valid, raw_fail,
    input wire [31:0] raw_word,
    output wire raw_ready,
    // Exclusive ML-KEM service.
    output wire kem_enable, kem_pk_ready, kem_ct_valid,
    output wire [31:0] kem_ct_word,
    input wire kem_pk_valid, kem_ct_ready, kem_result, kem_fault,
    input wire [31:0] kem_pk_word,
    input wire [255:0] share0, share1,
`ifdef QUARC_CHANNEL_SHARED
    output wire proof_use, verify_start, verify_valid, verify_last,
    output wire [7:0] verify_byte,
    input wire parked_key, proof_idle, verify_ready, proof_done, proof_ok,
    input wire [255:0] proof_id,
`endif
    // Exclusive managed signer.
    input wire key_valid, fault, sign_ready, message_ready, signature_valid, signature_last,
    input wire [7:0] signature_byte,
    output wire sign_i, sign_cancel, message_valid, message_last, signature_ready,
    output wire [7:0] message_byte,
    output wire [31:0] message_bytes,
    // Peer exchange.
    output wire pk_valid, ct_ready, challenge_valid, proof_ready,
    output wire [31:0] pk_word,
    input wire pk_ready, ct_valid, proof_valid,
    input wire [31:0] ct_word,
    input wire [7:0] proof_byte,
    output wire [63:0] challenge_id,
    output wire [255:0] public_key,
    output wire response_valid, response_last, finish_valid, confirm_ready,
    output wire [7:0] response_byte,
    output wire [95:0] finish_iv,
    output wire [127:0] finish_tag,
    input wire response_ready, finish_ready, confirm_valid,
    input wire [127:0] confirm_tag,
    // Application port.
    output wire [63:0] handle,
    input wire [63:0] requested_handle,
    input wire start, decrypt, abort_op,
    input wire [95:0] rx_iv,
    output wire [95:0] tx_iv,
    output wire issued, exhausted,
    input wire [15:0] aad_bytes, data_bytes,
    input wire [127:0] expected_tag,
    output wire ready, done, error,
    input wire in_valid, in_aad, in_last,
    input wire [127:0] in_data,
    output wire in_ready,
    input wire out_ready,
    output wire out_valid, out_tag, out_last,
    output wire [4:0] out_bytes,
    output wire [127:0] out_data
);
    typedef enum logic [4:0] {Idle, Collect, Launch, WaitHash, Join, Proof,
        Sign, Message, Signature, Send, TxTag, Receive, RxTag, Established, Fail} state_t;
    state_t state;
    localparam integer TimerBits = TimeoutBits > PacketTimeoutBits ? TimeoutBits : PacketTimeoutBits;
    logic [TimerBits-1:0] timer;
    logic packet_busy;
    logic [255:0] pin, identity, remote, scalar, digest_q;
    logic [9:0] count;
    logic [2:0] draws;
    logic seeded;
    logic [11:0] pos;
    logic [95:0] iv_q;
    wire slot_ready, slot_active, handles_exhausted, open_error, hs_ready, hs_error, spent;
    wire random_valid, random_fail;
    wire [31:0] random_word;
    wire permitted = por_n && rst_n && grant && !close_session && !random_fail;
    wire authorized = permitted && key_valid && !fault;
    wire negotiating = state != Idle && state != Fail && state != Established;
    wire timeout = negotiating && &timer[TimeoutBits-1:0];
    wire live = authorized && !timeout && state != Fail;
`ifdef QUARC_CHANNEL_SHARED
    // KEM and peer verification require the signer parked with a valid key.
    // The signing and packet paths still consume the full alarm immediately.
    wire exchange_live = permitted && parked_key && !timeout && state != Fail;
`else
    wire exchange_live = live;
`endif
    assign failed = state == Fail || timeout || fault || random_fail;
    assign connected = live && state == Established && slot_active;
    assign available = live && state == Idle && hs_ready && !handles_exhausted && !spent && !exhausted;
    assign sign_cancel = !live && (state == Message || state == Signature);
    assign kem_enable = exchange_live && (state == Collect || state == Launch || state == WaitHash || state == Join);

    // Advance the DRBG across session close. Never reuse a partially drawn scalar.
    wire draw = kem_enable && !seeded;
    quarc_random rng (.clk, .rst_n(por_n && rst_n && !wipe_i), .raw_valid, .raw_fail, .raw_word,
        .raw_ready, .ready(draw), .valid(random_valid), .fail(random_fail), .word_out(random_word));
    always_ff @(posedge clk) begin
        if (!kem_enable) begin draws <= 0; seeded <= 0; scalar <= 0; end
        else if (random_valid && draw) begin
            scalar <= {scalar[223:0],random_word};
            draws <= draws+1'b1;
            if (&draws) seeded <= 1;
        end
    end

    // SHA-256(device ID || public key || ciphertext), with one padding block.
    // Hash only words transferred to both consumers on the same edge.
    wire collecting = exchange_live && state == Collect;
    wire reading_pk = count >= 8 && count < 304;
    wire reading_ct = count >= 304 && count < 576;
    assign pk_valid = collecting && reading_pk && kem_pk_valid;
    assign pk_word = pk_valid ? kem_pk_word : 0;
    assign kem_pk_ready = collecting && reading_pk && pk_ready;
    assign ct_ready = collecting && reading_ct && kem_ct_ready;
    assign kem_ct_valid = collecting && reading_ct && ct_valid;
    assign kem_ct_word = kem_ct_valid ? ct_word : 0;
    wire load = collecting && (reading_pk ? pk_valid && pk_ready :
                               reading_ct ? ct_ready && ct_valid : 1'b1);
    wire [31:0] word_in = reading_pk ? kem_pk_word : ct_word;
    wire [31:0] stream_word = {word_in[7:0],word_in[15:8],word_in[23:16],word_in[31:24]};
    wire [31:0] hash_word = count < 8 ? identity[255-32*count[2:0]-:32] :
        count < 576 ? stream_word : count == 576 ? 32'h80000000 : count == 591 ? 32'd18432 : 0;
    wire hash_done;
    wire [255:0] binding;
`ifdef QUARC_CHANNEL_SHARED
    // Binding, transcript and HKDF never overlap. The digest is visible
    // only to its current owner, with a clear cycle between owners.
    wire hs_active, hs_start, hs_first, kdf_active, kdf_start, kdf_first;
    wire [511:0] hs_block, kdf_block;
    logic [511:0] assembly;
    always_ff @(posedge clk) begin
        if (!kem_enable) assembly <= 0;
        else if (load) assembly <= {assembly[479:0],hash_word};
    end
    wire hs_owner = live && state == Proof && hs_active;
    wire kdf_owner = live && state == Sign && kdf_active;
    wire sha_done;
    wire [255:0] sha_digest;
    assign hash_done = kem_enable && sha_done;
    assign binding = kem_enable ? sha_digest : 0;
    quarc_sha256_block hash (
        .clk, .rst_n(kem_enable || hs_owner || kdf_owner),
        .start(kem_enable ? state == Launch : hs_owner ? hs_start : kdf_owner && kdf_start),
        .first(kem_enable ? count == 16 : hs_owner ? hs_first : kdf_first), .load(1'b0),
        .block_in(kem_enable ? assembly : hs_owner ? hs_block : kdf_block),
        .done(sha_done), .digest(sha_digest)
    );
`else
    quarc_sha256_block #(.WordLoad(1)) hash (
        .clk, .rst_n(kem_enable), .start(state == Launch), .first(count == 16),
        .load, .block_in({480'b0,hash_word}), .done(hash_done), .digest(binding)
    );
`endif
    wire open_session, authenticated, kem_valid, x_valid;
    wire [255:0] session0, session1, shared, transcript;
    wire admit = state == Join && kem_result && seeded && hs_ready && !kem_fault;
    quarc_handshake #(.Profile("QuarcH02")) handshake (
`ifdef QUARC_CHANNEL_SHARED
        .sha_active(hs_active), .sha_start(hs_start), .sha_first(hs_first),
        .sha_block(hs_block), .sha_done(hs_owner && sha_done),
        .sha_digest(hs_owner ? sha_digest : 256'b0),
        .proof_use, .verify_start, .verify_valid, .verify_last, .verify_byte,
        .proof_idle, .verify_ready, .proof_done, .proof_ok, .proof_id,
`endif
        .exchange_clean, .clk, .por_n, .rst_n, .grant(exchange_live), .close_session, .start(admit),
        .fresh_scalar(seeded), .kem_result, .scalar, .peer(remote), .pinned_signer(pin),
        .kem_binding(binding), .share0, .share1, .ready(hs_ready), .error(hs_error),
        .exhausted(spent), .challenge_valid, .challenge_id, .public_key, .proof_valid,
        .proof_byte, .proof_ready, .open_ready(slot_ready), .open_session,
        .authenticated, .kem_valid, .x_valid, .session0, .session1, .shared, .transcript
    );

    // Device role separation. The signer verifies its signature before release.
    wire [319:0] statement = {"QuarcD02",digest_q};
    assign sign_i = live && state == Sign && slot_active && sign_ready;
    assign message_bytes = 40;
    assign message_valid = live && state == Message;
    assign message_last = message_valid && pos == 39;
    assign message_byte = message_valid ? statement[319-8*pos[5:0]-:8] : 0;
    wire frame_error = signature_valid && signature_last != (pos == 3308);
    assign response_valid = live && state == Signature && signature_valid && !frame_error;
    assign response_last = response_valid && signature_last;
    assign response_byte = response_valid ? signature_byte : 0;
    assign signature_ready = live && state == Signature && response_ready && !frame_error;

    // Reserve the first empty record in each direction for key confirmation.
    wire [63:0] slot_handle;
    wire [95:0] iv;
    wire packet_ready, complete, denied, sent, accepting, presenting, tag, last;
    wire [4:0] bytes_out;
    wire [127:0] data_out;
    assign confirm_ready = live && state == Receive && packet_ready;
    wire confirm = confirm_ready && confirm_valid;
    wire initiate = live && state == Send && packet_ready;
    // Negotiation and application records are mutually exclusive. Count
    // from acceptance through the last beat, including any backpressure.
    wire packet_timeout = packet_busy && &timer[PacketTimeoutBits-1:0];
    wire packet_abort = connected && (abort_op || packet_timeout);
    always_ff @(posedge clk) begin
        if (!connected || packet_abort) packet_busy <= 0;
        else if (start && ready) packet_busy <= 1;
        else if (complete || denied) packet_busy <= 0;
    end

    quarc_session_packets #(.BlockBits(BlockBits)) packets (
`ifdef QUARC_CHANNEL_SHARED
        .sha_active(kdf_active), .sha_start(kdf_start), .sha_first(kdf_first),
        .sha_block(kdf_block), .sha_done(kdf_owner && sha_done),
        .sha_digest(kdf_owner ? sha_digest : 256'b0),
`endif
        .slot_clean, .gcm_clean, .clk, .por_n, .rst_n, .grant(live), .close_session, .open_session,
        .authenticated, .kem_valid, .x_valid, .session0, .session1, .shared, .transcript,
        .open_ready(slot_ready), .active(slot_active), .handles_exhausted, .open_error,
        .handle(slot_handle), .requested_handle(connected ? requested_handle : slot_handle),
        .start(connected ? start : initiate || confirm), .decrypt(connected ? decrypt : state == Receive),
        .abort_op(packet_abort), .rx_iv(connected ? rx_iv : 96'b0), .tx_iv(iv),
        .issued(sent), .exhausted, .aad_bytes(connected ? aad_bytes : 16'b0),
        .data_bytes(connected ? data_bytes : 16'b0), .expected_tag(connected ? expected_tag : confirm_tag),
        .ready(packet_ready), .done(complete), .error(denied), .in_valid(connected && in_valid),
        .in_aad, .in_last, .in_data, .in_ready(accepting),
        .out_ready(connected ? out_ready : state == TxTag && finish_ready),
        .out_valid(presenting), .out_tag(tag), .out_last(last), .out_bytes(bytes_out), .out_data(data_out)
    );
    assign finish_valid = live && state == TxTag && presenting && tag;
    assign finish_iv = finish_valid ? iv_q : 0;
    assign finish_tag = finish_valid ? data_out : 0;
    assign handle = connected ? slot_handle : 0;
    assign ready = connected && packet_ready;
    assign done = connected && complete;
    assign error = connected && denied;
    assign issued = connected && sent;
    assign tx_iv = issued ? iv : 0;
    assign in_ready = connected && accepting;
    assign out_valid = connected && presenting;
    assign out_tag = out_valid && tag;
    assign out_last = out_valid && last;
    assign out_bytes = out_valid ? bytes_out : 0;
    assign out_data = out_valid ? data_out : 0;

    always_ff @(posedge clk) begin
        if (!live || state == Idle) begin
            timer <= 0; pos <= 0; count <= 0; iv_q <= 0;
            {pin,identity,remote,digest_q} <= 0;
            state <= Idle;
            if (timeout) state <= Fail;
            else if (begin_exchange && available) begin
                if (|pinned_signer && |device_id) begin
                    pin <= pinned_signer; identity <= device_id; remote <= peer;
                    state <= Collect;
                end else state <= Fail;
            end
        end else begin
            if (negotiating || (packet_busy && !(start && ready))) timer <= timer+1'b1;
            else timer <= 0;
            if ((kem_enable && kem_fault) || hs_error || open_error ||
                (negotiating && denied) || (state == Signature && frame_error)) state <= Fail;
            else case (state)
                Collect: if (load) begin
                    count <= count+1'b1;
                    if (&count[3:0]) state <= Launch;
                end
                Launch: state <= WaitHash;
                WaitHash: if (hash_done) begin
                    if (count == 592) state <= Join;
                    else state <= Collect;
                end
                Join: if (admit) state <= Proof;
                Proof: if (open_session) begin digest_q <= transcript; state <= Sign; end
                Sign: if (sign_i) state <= Message;
                Message: if (message_valid && message_ready) begin
                    if (message_last) begin state <= Signature; pos <= 0; end
                    else pos <= pos+1'b1;
                end
                Signature: if (response_valid && response_ready) begin
                    if (response_last) state <= Send;
                    else pos <= pos+1'b1;
                end
                Send: if (initiate) begin iv_q <= iv; state <= TxTag; end
                TxTag: if (complete) state <= Receive;
                Receive: if (confirm) state <= RxTag;
                RxTag: if (complete) state <= Established;
                Established: ;
                default: state <= Fail;
            endcase
        end
    end

`ifdef FORMAL
    logic past_valid = 0;
    logic signed_response, transmitted, received;
    always_ff @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!por_n);
`ifdef QUARC_CHANNEL_SHARED
        // Discharged by formal/channel_sign.sby for the shared service.
        if (past_valid && parked_key) assume(key_valid && !fault);
`endif
        if (!live || state == Idle) begin
            signed_response <= 0;
            transmitted <= 0;
            received <= 0;
        end else begin
            if (response_last && response_ready) signed_response <= 1;
            if (state == TxTag && complete && !denied) transmitted <= 1;
            if (state == RxTag && complete && !denied) received <= 1;
        end
        if (past_valid) begin
            if (state == Send || state == TxTag || state == Receive ||
                state == RxTag || state == Established) assert(signed_response);
            if (state == Receive || state == RxTag || state == Established) assert(transmitted);
            if (state == Established) assert(received);
            if (connected) assert(live && slot_active && signed_response && transmitted && received);
            else assert({handle,ready,done,error,issued,tx_iv,in_ready,out_valid,out_tag,
                         out_last,out_bytes,out_data} == 0);
            if (state == Established && $past(state != Established))
                assert($past(state == RxTag && complete && !denied && live));
            if (state == Proof && $past(state != Proof))
                assert($past(admit && live && seeded && kem_result && !kem_fault));
`ifdef QUARC_CHANNEL_SHARED
            if (exchange_live) assert(live);
            if (!live) assert(!kem_enable && !pk_valid && !ct_ready);
            if (state >= Collect && state <= Signature) assert(!signed_response);
            assert(!(hs_owner && kdf_owner));
            if (hs_owner || kdf_owner) assert(!kem_enable && binding == 0);
            if (kdf_owner) assert(signed_response == 0 && !connected);
`endif
            if (load && reading_pk) assert(kem_pk_valid && pk_ready && kem_pk_ready);
            if (load && reading_ct) assert(kem_ct_valid && kem_ct_ready && ct_ready);
            if (!$past(kem_enable)) assert(!seeded && scalar == 0);
            if ($past(timeout)) assert(state == Fail);
            if (packet_busy) assert(state == Established || state == Fail);
            if (packet_timeout && connected) assert(packet_abort && !timeout);
            if ($past(!connected || packet_abort)) assert(!packet_busy);
            else if ($past(start && ready)) assert(packet_busy && timer == 0);
            else if ($past(complete || denied)) assert(!packet_busy);
            else if ($past(packet_busy)) assert(packet_busy && timer == $past(timer)+1'b1);
            else assert(!packet_busy);
            if (!authorized || timeout) assert(!connected && !sign_i && !response_valid);
        end
    end
`endif
endmodule
`default_nettype wire
