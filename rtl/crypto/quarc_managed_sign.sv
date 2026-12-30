// SPDX-License-Identifier: CERN-OHL-P-2.0
// Volatile private signing service. Trusted supervisor supplies policy,
// caller identity, session grant and operation permissions.
`timescale 1ns/1ps
`default_nettype none
module quarc_managed_sign #(parameter bit SharedXof = 0) (
`ifdef QUARC_CHANNEL_SHARED
    input wire proof_use, verify_start, verify_valid, verify_last,
    input wire [7:0] verify_byte,
    output wire parked_key, proof_idle, proof_ready, proof_done, proof_ok,
    output wire [255:0] proof_id, public_id,
`elsif QUARC_SIGN_AUTH
    // Private verifier port for the one-shot supervisor, only while empty.
    input wire auth_use, auth_start, auth_valid, auth_last,
    input wire [7:0] auth_byte,
    output wire auth_ready, auth_done, auth_verified,
    output wire [255:0] auth_signer,
`endif
    input wire clk, rst_n, wipe_i,
    input wire policy_valid_i, policy_fault_i, lifecycle_fault_i,
    input wire [1:0] policy_state_i, lifecycle_i,
    input wire boot_confirmed_i, transition_i, grant_i,
    input wire [31:0] owner_i,
    input wire generate_grant_i, sign_grant_i,
    input wire raw_valid, raw_fail,
    input wire [31:0] raw_word,
    output wire raw_ready,
    input wire generate_i, sign_i,
    output wire generate_ready, sign_ready, key_valid, fault, wiped,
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
    typedef enum logic [4:0] {Erase, Empty, Generate, Loaded, Receive, Capture,
        BeginCheck, FetchPk, FeedPk, FetchSig, FeedSig, FetchMsg, FeedMsg,
        Verdict, WaitClear, FetchOutput, OutputByte, ClearPacket} phase_t;
    phase_t phase;
    logic [31:0] owner;
    logic [12:0] length, pos;
    logic occupied, failed, wipe_seen, engine_cancel;
    wire trusted = policy_valid_i && !policy_fault_i && !lifecycle_fault_i &&
                   policy_state_i == 2 && lifecycle_i == 2 && !transition_i &&
                   boot_confirmed_i && grant_i && owner_i != 0;
    wire signing = phase >= Receive && phase <= OutputByte;
    wire denial = occupied && (!trusted || owner_i != owner ||
                  (phase == Generate && !generate_grant_i) || (signing && !sign_grant_i));
    wire rng_fault, core_fault, verified, verify_done, verify_idle, verify_ready;
    wire core_generate, core_sign, core_key, core_ready, core_valid, core_last;
    wire [7:0] core_pk, core_byte;
    logic [8:0] sig_q;
    wire parity_error = (phase == FeedSig || phase == OutputByte) && ^sig_q;
    wire bad_frame = phase == Capture && core_valid && core_last != (pos == 3308);
    wire invalid = (phase == Verdict && verify_done && !verified) || parity_error || bad_frame;
    wire service_alarm = raw_fail || denial || (occupied && (rng_fault || core_fault));
    wire alarm = service_alarm || invalid;
    // Give each RAM a single reset edge, then clock through the entire
    // erase even if authorization stays low or the wipe request stays high.
    wire cancel = (wipe_i && !wipe_seen) || (occupied && (alarm || wipe_i));
    wire healthy = rst_n && !wipe_i && !failed && !service_alarm && trusted;
    wire enabled = healthy && !invalid;
    wire active = enabled && occupied;
    assign fault = rst_n && (failed || alarm);
    assign wiped = rst_n && phase == Empty && !occupied && core_generate && verify_idle;
`ifdef QUARC_CHANNEL_SHARED
    // A peer may use the verifier only while the private signer is parked.
    // A withdrawn request aborts once, then the verifier sweeps to idle.
    // Framing, verdict and packet parity checks are inactive in Loaded.
    // Keep their RAM-to-alarm path out of the peer exchange grant.
    assign parked_key = phase == Loaded && healthy && occupied && core_key;
    wire borrowing = phase == Loaded && proof_use;
    wire [255:0] peer_id, generated_id;
    assign public_id = key_valid ? generated_id : 0;
    logic checking;
    wire interrupted = checking && !borrowing;
    always_ff @(posedge clk) begin
        if (!rst_n || !borrowing || verify_done || engine_cancel) checking <= 0;
        else if (verify_start && verify_idle) checking <= 1;
    end
    assign proof_idle = phase == Loaded && verify_idle;
    assign proof_ready = borrowing && checking && verify_ready;
    assign proof_done = borrowing && checking && verify_done;
    assign proof_ok = proof_done && verified;
    assign proof_id = proof_ok ? peer_id : 0;
`elsif QUARC_SIGN_AUTH
    wire borrowing = phase == Empty && auth_use;
    assign auth_ready = borrowing && verify_ready;
    assign auth_done = borrowing && verify_done;
    assign auth_verified = borrowing && verified;
`else
    wire borrowing = 0;
`endif
    assign generate_ready = enabled && !borrowing && wiped && generate_grant_i && !sign_i;
    assign key_valid = active && core_key && phase != Generate;
    assign sign_ready = key_valid && !borrowing && phase == Loaded && sign_grant_i &&
                        core_sign && verify_idle && !generate_i && message_bytes <= 4096;
    wire generate_start = generate_ready && generate_i && !sign_i;
    wire sign_start = sign_ready && sign_i && !generate_i;

    wire random_valid, random_ready;
    wire [31:0] random_word;
    // Do not feed the DRBG's own fault back through its combinational
    // reset path. The sampled cancellation drops occupied on the next edge.
    quarc_random random_source (
        .clk, .rst_n(rst_n && occupied && !wipe_i && !denial),
        .raw_valid, .raw_fail, .raw_word, .raw_ready,
        .ready(random_ready), .valid(random_valid), .fail(rng_fault), .word_out(random_word)
    );
    wire pk_read = phase == FetchPk || phase == FeedPk;
    // Only one controller ever owns SHAKE. Force a full clear throughout
    // unowned phases, including the handoff from capture to verification.
    // Request = {clear, shake128, absorb, finish, take, octet}.
    // Response = {ready, valid, output byte}. Inactive clients see zero.
    wire [12:0] sign_request, verify_request;
    wire [9:0] sign_response, verify_response;
    if (SharedXof) begin : shared_engine
        wire signing_owner = phase == Generate || phase == Receive || phase == Capture;
        wire checking_owner = borrowing || (phase >= FetchPk && phase <= Verdict);
        wire [12:0] request = signing_owner ? sign_request : verify_request;
        wire [9:0] response;
        wire clear = !(signing_owner || checking_owner) || request[12];
`ifdef QUARC_SIGN_LANE_XOF
        quarc_mldsa_lane_xof xof (
`else
        quarc_mldsa_xof xof (
`endif
            .clk, .rst_n(rst_n && !engine_cancel), .clear,
            .shake128(request[11]), .absorb(request[10]), .finish(request[9]),
            .take(request[8]), .octet(request[7:0]),
            .ready(response[9]), .valid(response[8]), .out(response[7:0])
        );
`ifdef FORMAL
        always_comb assert(!(signing_owner && checking_owner));
`endif
        assign sign_response = signing_owner ? response : 0;
        assign verify_response = checking_owner ? response : 0;
    end else begin : dedicated_engines
        assign sign_response = 0;
        assign verify_response = 0;
    end
    quarc_mldsa_sign_core #(.ExternalXof(SharedXof)) signer (
`ifdef QUARC_CHANNEL_SHARED
        .public_id(generated_id),
`else
        .public_id(),
`endif
        .xof_request(sign_request), .xof_response(sign_response),
        .clk, .rst_n, .wipe_i(engine_cancel), .random_fail(1'b0),
        .random_valid, .random_ready, .random_word,
        .generate_i(generate_start), .sign_i(sign_start),
        .generate_ready(core_generate), .sign_ready(core_sign),
        .key_valid(core_key), .fault(core_fault),
        .public_addr(pk_read ? pos[10:0] : public_addr), .public_byte(core_pk),
        .message_bytes, .message_byte, .message_last,
        .message_valid(phase == Receive && message_valid), .message_ready(core_ready),
        .signature_ready(phase == Capture), .signature_valid(core_valid),
        .signature_last(core_last), .signature_byte(core_byte)
    );
    assign public_byte = key_valid && phase == Loaded ? core_pk : 0;
    assign message_ready = active && phase == Receive && core_ready;
    assign signature_valid = key_valid && phase == OutputByte;
    assign signature_last = signature_valid && pos == 3308;
    assign signature_byte = signature_valid ? sig_q[7:0] : 0;

    // Replay the accepted message and buffered signature from private RAM.
    logic [7:0] message [0:4095], msg_q;
    logic [8:0] packet [0:3308];
    wire clearing = phase == Erase || phase == ClearPacket;
    wire store_message = message_valid && message_ready;
    always_ff @(posedge clk) begin
        if (clearing || store_message)
            message[pos[11:0]] <= clearing ? 0 : message_byte;
        if ((clearing && pos < 3309) || (phase == Capture && core_valid))
            packet[pos[11:0]] <= clearing ? 0 : {^core_byte,core_byte};
        if (clearing) begin sig_q <= 0; msg_q <= 0; end
        else begin
            if (phase == FetchMsg) msg_q <= message[pos[11:0]];
            if (phase == FetchSig || phase == FetchOutput) sig_q <= packet[pos[11:0]];
        end
    end
    wire feeding = phase == FeedPk || phase == FeedSig || phase == FeedMsg;
    wire last_byte = (phase == FeedSig && pos == 3308 && length == 0) ||
                     (phase == FeedMsg && pos+1'b1 == length);
    wire [7:0] replay = phase == FeedPk ? core_pk : phase == FeedSig ? sig_q[7:0] : msg_q;
    quarc_mldsa_verify_core #(.ScrubWorkspace(1), .ExternalXof(SharedXof)) verifier (
        .xof_request(verify_request), .xof_response(verify_response),
        .clk, .rst_n, .context_bytes(8'b0),
`ifdef QUARC_CHANNEL_SHARED
        .abort_i(engine_cancel || interrupted),
        .start(borrowing ? verify_start && verify_idle : phase == BeginCheck && verify_idle),
        .message_bytes(borrowing ? 32'd32 : {19'b0,length}),
        .valid(borrowing ? verify_valid && checking : feeding),
        .last(borrowing ? verify_last : last_byte),
        .octet(borrowing ? verify_byte : replay), .signer_o(peer_id),
`else
        .abort_i(engine_cancel),
`ifdef QUARC_SIGN_AUTH
        .start(borrowing ? auth_start : phase == BeginCheck && verify_idle),
        .message_bytes(borrowing ? 32'd56 : {19'b0,length}),
        .valid(borrowing ? auth_valid : feeding), .last(borrowing ? auth_last : last_byte),
        .octet(borrowing ? auth_byte : replay), .signer_o(auth_signer),
`else
        .start(phase == BeginCheck && verify_idle), .message_bytes({19'b0,length}),
        .valid(feeding), .last(last_byte), .octet(replay), .signer_o(),
`endif
`endif
        .idle(verify_idle), .ready(verify_ready), .done(verify_done), .verified
    );

    always_ff @(posedge clk) begin
        wipe_seen <= wipe_i;
        engine_cancel <= rst_n && cancel;
        if (!rst_n) failed <= 0;
        else if (wipe_i) failed <= 0;
        else if (alarm) failed <= 1;
        if (!rst_n || cancel) begin
            phase <= Erase;
            pos <= 0;
            length <= 0;
            occupied <= 0;
            owner <= 0;
        end else case (phase)
            Erase, ClearPacket: begin
                if (pos < 4095) pos <= pos+1'b1;
                else if (verify_idle) begin
                    pos <= 0;
                    if (phase == Erase) phase <= Empty;
                    else phase <= Loaded;
                end
            end
            Empty: if (generate_start) begin
                owner <= owner_i;
                occupied <= 1;
                phase <= Generate;
            end
            Generate: if (core_key && core_sign) phase <= Loaded;
            Loaded: if (sign_start) begin
                length <= message_bytes[12:0];
                pos <= 0;
                if (message_bytes == 0) phase <= Capture;
                else phase <= Receive;
            end
            Receive: if (store_message) begin
                pos <= pos+1'b1;
                if (message_last) begin pos <= 0; phase <= Capture; end
            end
            Capture: if (core_valid) begin
                pos <= pos+1'b1;
                if (core_last) begin pos <= 0; phase <= BeginCheck; end
            end
            BeginCheck: if (verify_idle) phase <= FetchPk;
            FetchPk: phase <= FeedPk;
            FeedPk: if (verify_ready) begin
                pos <= pos+1'b1;
                phase <= FetchPk;
                if (pos == 1951) begin pos <= 0; phase <= FetchSig; end
            end
            FetchSig: phase <= FeedSig;
            FeedSig: if (verify_ready) begin
                pos <= pos+1'b1;
                phase <= FetchSig;
                if (pos == 3308) begin
                    pos <= 0;
                    if (length == 0) phase <= Verdict;
                    else phase <= FetchMsg;
                end
            end
            FetchMsg: phase <= FeedMsg;
            FeedMsg: if (verify_ready) begin
                pos <= pos+1'b1;
                phase <= FetchMsg;
                if (last_byte) begin pos <= 0; phase <= Verdict; end
            end
            Verdict: if (verify_done && verified) phase <= WaitClear;
            WaitClear: if (verify_idle) phase <= FetchOutput;
            FetchOutput: phase <= OutputByte;
            OutputByte: if (signature_ready) begin
                pos <= pos+1'b1;
                phase <= FetchOutput;
                if (signature_last) begin pos <= 0; phase <= ClearPacket; end
            end
            default: begin failed <= 1; phase <= Erase; pos <= 0; end
        endcase
    end

`ifdef FORMAL
`ifdef QUARC_CHANNEL_SHARED
    logic past_valid = 0;
    logic approved;
    always_ff @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!rst_n);
        if (!rst_n || cancel || phase == Loaded || phase == Erase) approved <= 0;
        else if (phase == Verdict && verify_done) approved <= verified;
        if (past_valid) begin
            assert(parked_key == (phase == Loaded && key_valid && !fault));
            if (borrowing) assert(!sign_start && !signature_valid && !feeding && !message_ready);
            if (proof_done || proof_ready) assert(borrowing && checking);
            if (!proof_ok) assert(proof_id == 0);
            if (proof_ok) assert(proof_done && verified && verify_done);
            if ($past(interrupted)) assert(!checking);
            if (phase == WaitClear || phase == FetchOutput || phase == OutputByte)
                assert(approved);
            if (signature_valid) assert(approved && !borrowing && !proof_done);
            if (phase == WaitClear && $past(phase != WaitClear))
                assert($past(phase == Verdict && verified && verify_done && !borrowing));
        end
    end
`endif
`endif
endmodule
`default_nettype wire
