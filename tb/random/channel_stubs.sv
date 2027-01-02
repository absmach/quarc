// SPDX-License-Identifier: Apache-2.0
// Stand-ins for the two long computations inside quarc_channel. They keep the
// ports and the start, busy and cancel behaviour. The test writes the answers.
// The real blocks have their own tests.
`timescale 1ns/1ps
`default_nettype none
module quarc_x25519 (
    output wire x_clean,
    input wire clk, rst_n, grant, abort_op, start, public_op,
    input wire [255:0] scalar, peer,
    output wire ready, done, error,
    output wire [255:0] public_key, shared
);
    logic busy, op, good /* verilator public_flat_rw */, bad /* verilator public_flat_rw */;
    logic [255:0] k, u, answer /* verilator public_flat_rw */;
    logic [2:0] sweep;
    wire live = rst_n && grant && !abort_op;
    assign x_clean = !busy && sweep == 0;
    assign ready = live && x_clean;
    assign done = live && busy && good;
    assign error = live && busy && bad;
    assign public_key = done && op ? answer : 0;
    assign shared = done && !op ? answer : 0;
    always_ff @(posedge clk) begin
        if (!live || done || error) begin
            busy <= 0; k <= 0; u <= 0; op <= 0;
            sweep <= 7;
        end else if (sweep != 0) sweep <= sweep - 1'b1;
        else if (start && ready) begin
            busy <= 1; op <= public_op; k <= scalar; u <= peer;
        end
    end
endmodule

module quarc_mldsa_verify #(parameter bit ScrubWorkspace = 0) (
    input wire clk, rst_n, start, abort_i,
    input wire [31:0] message_bytes,
    input wire [7:0] context_bytes,
    input wire valid, last,
    input wire [7:0] octet,
    output wire ready, idle, done, verified,
    output wire [255:0] signer_o
);
    logic reading, waiting;
    logic stall /* verilator public_flat_rw */, finish /* verilator public_flat_rw */;
    logic verdict /* verilator public_flat_rw */;
    logic [255:0] signer /* verilator public_flat_rw */;
    assign idle = rst_n && !reading && !waiting;
    assign ready = rst_n && reading && !stall;
    assign done = rst_n && waiting && finish;
    assign verified = done && verdict;
    assign signer_o = done ? signer : 0;
    always_ff @(posedge clk) begin
        if (!rst_n || abort_i || done) begin reading <= 0; waiting <= 0; end
        else if (idle && start) reading <= message_bytes == 32 && context_bytes == 0;
        else if (ready && valid && last) begin reading <= 0; waiting <= 1; end
    end
endmodule

// One word with every status output, so the test reads them in one go.
module channel_flags (
    input wire connected, failed, available, raw_ready, sign_cancel,
        kem_enable, pk_valid, ct_ready, kem_pk_ready, kem_ct_valid,
        challenge_valid, proof_ready, sign_i, message_valid, response_valid,
        signature_ready, finish_valid, confirm_ready, ready, issued,
        in_ready, out_valid, done, error
);
    wire [23:0] flags /* verilator public_flat_rd */ = {connected, failed, available, raw_ready, sign_cancel,
        kem_enable, pk_valid, ct_ready, kem_pk_ready, kem_ct_valid,
        challenge_valid, proof_ready, sign_i, message_valid, response_valid,
        signature_ready, finish_valid, confirm_ready, ready, issued,
        in_ready, out_valid, done, error};
endmodule
bind quarc_channel channel_flags status (.*);
`default_nettype wire
