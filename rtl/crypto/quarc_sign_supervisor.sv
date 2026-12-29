// SPDX-License-Identifier: CERN-OHL-P-2.0
// One signed authorization per trusted challenge. See docs/managed-sign.md.
`timescale 1ns/1ps
`default_nettype none
module quarc_sign_supervisor #(
    parameter integer DeadlineBits = 26
) (
    input wire clk, rst_n,
    // Protected platform inputs. Hold stable until done or fault, then
    // lower grant for a clock and retire the challenge even on abort.
    input wire grant_i, policy_valid_i, policy_fault_i, lifecycle_fault_i,
    input wire [1:0] policy_state_i, lifecycle_i,
    input wire boot_confirmed_i, transition_i,
    input wire [31:0] owner_i,
    input wire [255:0] anchor_i, challenge_i,
    input wire raw_valid, raw_fail,
    input wire [31:0] raw_word,
    output wire raw_ready,
    // Untrusted request. Capture the payload once, then stream pk || sig.
    input wire start_i,
    input wire [127:0] payload_i,
    output wire ready_o,
    input wire valid_i, last_i,
    input wire [7:0] byte_i,
    output wire accept_o,
    // Response is ephemeral pk || signature. Discard unless done_o.
    output wire valid_o, last_o,
    output wire [7:0] byte_o,
    input wire accept_i,
    output wire done_o, fault_o, wiped_o
);
    typedef enum logic [3:0] {Closed, Armed, Launch, Proof, Transcript, Verdict,
        Generate, ReadPk, SendPk, Request, Message, Signature, Clear, Done, Failed} state_t;
    state_t state;
    logic [12:0] pos;
    logic [255:0] anchor, challenge;
    logic [31:0] owner;
    logic [127:0] payload;
    wire trusted = rst_n && grant_i && policy_valid_i && !policy_fault_i &&
                   !lifecycle_fault_i && policy_state_i == 2 && lifecycle_i == 2 &&
                   boot_confirmed_i && !transition_i && !raw_fail;
    wire pending = state >= Launch && state <= Clear;
    wire timeout;
    quarc_crypto_watchdog #(.CounterBits(DeadlineBits)) deadline (
        .clk_i(clk), .grant_i(rst_n && grant_i), .pending_i(pending),
        .timeout_o(timeout), .restart_o()
    );
    wire live = trusted && !timeout && anchor == anchor_i &&
                owner == owner_i && challenge == challenge_i;
    wire auth_ready, auth_done, auth_verified, generate_ready, sign_ready, key_valid;
    wire message_ready, signature_valid, signature_last, service_fault;
    wire [255:0] auth_signer;
    wire [7:0] public_byte, signature_byte;
    assign ready_o = state == Armed && trusted && wiped_o && !service_fault &&
                     |owner_i && |anchor_i && |challenge_i;
    assign accept_o = live && state == Proof && auth_ready;
    wire framing_error = accept_o && valid_i && last_i != (pos == 5260);
    // Exact 56-byte transcripts, most significant byte first. The response
    // domain cannot be replayed as a new authority signature.
    wire [447:0] transcript = {state == Message ? "QSR1" : "QSA1",owner,challenge,payload};
    wire [7:0] octet = transcript[447 - 8*pos[5:0] -: 8];
    wire auth_use = state >= Launch && state <= Verdict;
    wire wipe = !live || state == Clear || state == Failed || state == Closed;
    quarc_managed_sign #(.SharedXof(1)) service (
        .clk, .rst_n, .wipe_i(wipe), .policy_valid_i, .policy_fault_i,
        .lifecycle_fault_i, .policy_state_i, .lifecycle_i, .boot_confirmed_i,
        .transition_i, .grant_i(live), .owner_i(owner),
        .generate_grant_i(live), .sign_grant_i(live),
        .raw_valid, .raw_fail, .raw_word, .raw_ready,
        .auth_use, .auth_start(state == Launch),
        .auth_valid((state == Proof && valid_i) || state == Transcript),
        .auth_last(state == Transcript && pos == 55),
        .auth_byte(state == Proof ? byte_i : octet),
        .auth_ready, .auth_done, .auth_verified, .auth_signer,
        .generate_i(state == Generate), .generate_ready,
        .sign_i(state == Request), .sign_ready, .key_valid,
        .fault(service_fault), .wiped(wiped_o),
        .public_addr(pos[10:0]), .public_byte,
        .message_bytes(32'd56), .message_byte(octet),
        .message_valid(state == Message), .message_last(pos == 55), .message_ready,
        .signature_valid, .signature_last, .signature_byte,
        .signature_ready(state == Signature && accept_i)
    );

    assign valid_o = live && key_valid && ((state == SendPk && sign_ready) ||
                     (state == Signature && signature_valid));
    assign byte_o = valid_o ? (state == SendPk ? public_byte : signature_byte) : 0;
    assign last_o = valid_o && state == Signature && signature_last;
    assign done_o = state == Done && live && wiped_o;
    assign fault_o = rst_n && (state == Failed || (pending && (!live || service_fault)));

    always_ff @(posedge clk) begin
        if (!rst_n || !grant_i) begin
            state <= rst_n ? Armed : Closed;
            pos <= 0; owner <= 0; anchor <= 0; challenge <= 0; payload <= 0;
        end else if (pending && (!live || service_fault || framing_error)) begin
            state <= Failed;
        end else case (state)
            Closed, Done, Failed: ;
            Armed: if (start_i && ready_o) begin
                owner <= owner_i; challenge <= challenge_i;
                anchor <= anchor_i; payload <= payload_i;
                state <= Launch;
            end
            Launch: state <= Proof;
            Proof: if (valid_i && accept_o) begin
                if (last_i) begin pos <= 0; state <= Transcript; end
                else pos <= pos+1'b1;
            end
            Transcript: if (auth_ready) begin
                if (pos == 55) begin pos <= 0; state <= Verdict; end
                else pos <= pos+1'b1;
            end
            Verdict: if (auth_done)
                state <= auth_verified && auth_signer == anchor ? Generate : Failed;
            Generate: if (generate_ready) state <= ReadPk;
            ReadPk: if (sign_ready) state <= SendPk;
            SendPk: if (valid_o && accept_i) begin
                if (pos == 1951) begin pos <= 0; state <= Request; end
                else begin pos <= pos+1'b1; state <= ReadPk; end
            end
            Request: if (sign_ready) state <= Message;
            Message: if (message_ready) begin
                if (pos == 55) begin pos <= 0; state <= Signature; end
                else pos <= pos+1'b1;
            end
            Signature: if (valid_o && accept_i && last_o) state <= Clear;
            Clear: if (wiped_o) state <= Done;
            default: state <= Failed;
        endcase
    end
endmodule
`default_nettype wire
