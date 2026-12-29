// SPDX-License-Identifier: CERN-OHL-P-2.0
// Private ML-KEM-768 slot 1. The caller supplies live per-operation
// authorization and a watchdog abort. Only the media port is untrusted.
`timescale 1ns/1ps
`default_nettype none
module quarc_persistent_kem (
    input wire clk, rst_n, grant, abort_op, request, rotate_i,
    input wire [1:0] op, // 0 restore, 1 generate, 2 retire, 3 decapsulate
    input wire [31:0] owner,
    input wire [63:0] expected_epoch,
    output wire ready, usable,
    output logic done, error,
    input wire entropy_valid, entropy_fail,
    input wire [31:0] entropy_word,
    output wire entropy_ready,
    input wire [8:0] pk_addr,
    output wire pk_valid,
    output wire [31:0] pk_data,
    input wire ct_valid,
    output wire ct_ready,
    input wire [31:0] ct_data,
    output wire session_valid,
    output wire [255:0] session0, session1,
    input wire root_valid, anchor_valid, occupied, bank,
    input wire [255:0] root_key,
    input wire [31:0] saved_owner,
    input wire [63:0] epoch, high_water,
    output wire reserve_req, commit_req, commit_bank, commit_occupied,
    output wire [63:0] ticket,
    output wire [31:0] commit_owner,
    input wire anchor_ack, anchor_error,
    output wire media_req, media_write, media_bank,
    output wire [8:0] media_index,
    output wire [127:0] media_wdata,
    input wire media_idle, media_done, media_error,
    input wire [127:0] media_rdata
);
    logic [8:0] count;
    wire engine_run, engine_start, gen, engine_wipe, engine_done, clean, failed;
    wire pair_valid, key_ready, pair_ready, key_valid;
    wire [31:0] pair0, pair1, key0, key1, pk;
    wire [255:0] result0, result1;
    assign ct_ready = usable && !request && count < 272;
    assign pk_data = pk_valid && pk_addr < 296 ? pk : 0;
    assign session0 = session_valid ? result0 : 0;
    assign session1 = session_valid ? result1 : 0;
    always_ff @(posedge clk) begin
        if (!engine_run || (request && ready)) count <= 0;
        else if (ct_ready && ct_valid) count <= count + 1'b1;
    end
    quarc_persistent_kue controller (.op({1'b0,op}), .ct_full(count == 272), .*);
    kem_engine engine (
        .clk, .rst_n(engine_run), .start(engine_start),
        .keygen(gen), .encaps(1'b0), .wipe_req(engine_wipe),
        .done(engine_done), .clean, .abort_op(failed),
        .entropy_valid, .entropy_fail, .entropy_word, .entropy_ready,
        .pair_ready, .pair_valid, .pair0, .pair1,
        .key_valid, .key_ready, .key0, .key1,
        .ct_we(ct_valid && ct_ready), .ct_addr(count), .ct_data,
        .pk_addr, .pk_data(pk), .pk_we(1'b0), .pk_write_addr(9'b0),
        .ct_read_addr(9'b0), .ct_result(), .session0(result0), .session1(result1)
    );
endmodule
`default_nettype wire
