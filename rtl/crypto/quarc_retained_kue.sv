// SPDX-License-Identifier: CERN-OHL-P-2.0
// Private controller for slot 1. No CPU bus. The caller authenticates each
// operation, validates ciphertext length and supplies a watchdog abort.
`timescale 1ns/1ps
`default_nettype none
module quarc_retained_kue (
    input wire clk_i, cold_ni, rst_ni, wipe_i,
    output wire wipe_done_o, storage_fault,
    input wire req_i, grant_i, abort_i,
    input wire [2:0] op_i,
    input wire [31:0] owner_i, epoch_i,
    output wire [31:0] epoch_o,
    output wire ready_o, retained_o, usable_o,
    output logic done_o, error_o,
    // Private kem_engine interface
    output wire start_o, keygen_o, wipe_req_o, engine_rst_no,
    input wire engine_done_i, engine_clean_i, engine_abort_i,
    input wire pair_valid_i,
    output wire pair_ready_o,
    input wire [31:0] pair0_i, pair1_i,
    output wire key_valid_o,
    input wire key_ready_i,
    output wire [31:0] key0_o, key1_o
);
    localparam logic [2:0] Restore = 0, Generate = 1, Retire = 2, Decap = 3, Encap = 4;
    logic busy, wiping;
    logic [2:0] op;
    logic [31:0] owner;
    wire idle, commit, populated, start, load, send_key, engine_wipe;
    wire saved, available, erased, staged, stored, rejected, receiving, restoring;
    wire [31:0] restored0, restored1, q0, q1;
    wire live = cold_ni && rst_ni && !wipe_i && !storage_fault;
    wire granted = grant_i && !abort_i && !engine_abort_i;
    wire current = epoch_i == epoch_o;
    wire bound = granted && owner_i == owner;
    wire restore = busy && op == Restore;
    wire generate_key = busy && op == Generate;
    wire encap = busy && op == Encap;
    wire retire = busy && op == Retire;
    wire decap = busy && op == Decap;
    wire fault = busy && ((!retire && (!bound || !current)) || rejected ||
                          (!retire && idle) || (generate_key && engine_done_i && !staged));
    wire revoked = populated && !bound && !retire;
    wire flush = ((wipe_i || storage_fault) && !wiping) || revoked || fault || (retire && stored);
    wire run = cold_ni && rst_ni && !flush;
    wire request = ready_o && req_i;
    wire permitted = granted && current &&
        (op_i == Encap || (op_i == Restore && saved && !populated) ||
         (op_i == Generate && !saved && !populated && !(&epoch_o)) ||
         (op_i == Retire && saved) ||
         (op_i == Decap && usable_o));
    wire accept = request && permitted;

    assign ready_o = live && idle && available && !busy && !revoked;
    assign retained_o = ready_o && saved;
    assign usable_o = retained_o && populated && bound && current;
    assign wipe_done_o = wipe_i && wiping && erased && idle;
    assign start_o = run && live && start && (generate_key || decap || encap);
    assign keygen_o = generate_key;
    // A completed session survives ordinary engine cleanup. Reset it
    // along with the volatile slot on revocation, retirement or wipe.
    assign engine_rst_no = run;
    assign wipe_req_o = engine_wipe || restore;
    assign pair_ready_o = live && generate_key && load && receiving;
    assign key_valid_o = live && decap && send_key;
    assign key0_o = key_valid_o ? q0 : 0;
    assign key1_o = key_valid_o ? q1 : 0;

    always_ff @(posedge clk_i) begin
        done_o <= 0;
        error_o <= 0;
        wiping <= cold_ni && rst_ni && (wipe_i || storage_fault);
        if (!live) begin
            busy <= 0;
            op <= 0;
            owner <= 0;
        end else if (fault || revoked) begin
            busy <= 0;
            owner <= 0;
            error_o <= busy;
        end else if (request) begin
            if (permitted) begin
                op <= op_i;
                owner <= owner_i;
                busy <= 1;
            end else error_o <= 1;
        end else if (busy && (commit || (retire && stored))) begin
            busy <= 0;
            done_o <= 1;
        end
    end

    // A restore uses the enforcer's private load sequence, with the
    // arithmetic engine held in cleanup. Its final input is never a commit.
    kue #(.OmitSlotZero(1)) slots (
        .clk(clk_i), .rst_n(run),
        .bus_req(accept && op_i != Retire), .bus_we(1'b1), .bus_be(4'hf),
        .bus_addr(8'b0), .bus_wdata(op_i == Encap ? 32'h05 : op_i == Decap ? 32'h11 : 32'h12),
        .bus_rdata(), .bus_ack(), .irq_done(), .irq_error(),
        .idle(idle), .commit(commit), .slot_valid(populated),
        .provision_ok(1'b1), .erase_ok(1'b0), .grant_slot(3'd1),
        .policy(4'he), .use_limit(16'b0), .engine_ready(1'b1),
        .engine_start(start), .engine_keygen(), .engine_encaps(),
        .engine_done(restore ? stored : engine_done_i),
        .engine_clean(engine_clean_i), .engine_abort(engine_abort_i),
        .wipe_req(engine_wipe),
        .pair_valid(restore ? restoring : (generate_key && receiving && pair_valid_i)),
        .pair_ready(load), .in0(restore ? restored0 : pair0_i),
        .in1(restore ? restored1 : pair1_i),
        .key_valid(send_key), .key_ready(key_ready_i), .out0(q0), .out1(q1)
    );

    quarc_retained_slot retained (
        .clk_i, .cold_ni, .rst_ni, .wipe_i, .wipe_done_o(erased), .storage_fault,
        .req_i(accept && op_i <= Retire), .grant_i, .op_i(op_i[1:0]), .owner_i, .epoch_i,
        .ready_o(available), .valid_o(saved), .epoch_o,
        .done_o(stored), .error_o(rejected),
        .in_valid_i(generate_key && load && pair_valid_i), .in_ready_o(receiving),
        .in0_i(pair0_i), .in1_i(pair1_i),
        .publish_i(generate_key && commit), .abort_i(abort_i || engine_abort_i || (error_o && !available)),
        .staged_o(staged), .out_valid_o(restoring), .out_ready_i(restore && load),
        .out0_o(restored0), .out1_o(restored1)
    );
endmodule
`default_nettype wire
