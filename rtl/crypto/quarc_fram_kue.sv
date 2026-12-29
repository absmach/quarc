// SPDX-License-Identifier: CERN-OHL-P-2.0
// FPGA lab trust domain. The wrapping key and anchor survive a warm
// processor reset only. No fixed key or plaintext is stored on the SPI bus.
`timescale 1ns/1ps
`default_nettype none
module quarc_fram_kue (
    input wire clk, cold_n, rst_n, wipe_all, retain_grant,
    output wire wipe_done, ready, saved, usable, finished, failed,
    input wire request, ct_full,
    input wire [2:0] operation,
    output wire engine_rst_n, start, generating, wipe,
    input wire done, clean, abort_op, pair_valid, key_ready,
    input wire [31:0] pair0, pair1,
    output wire pair_ready, key_valid,
    output wire [31:0] key0, key1,
    input wire entropy_valid, entropy_fail, engine_ready,
    input wire [31:0] entropy_word,
    output wire entropy_ready, engine_valid, initializing,
    output wire fram_cs_n, fram_sck, fram_mosi, storage_fault,
    input wire fram_miso
);
    logic [255:0] root_key;
    logic [2:0] words;
    logic root_valid, occupied, bank, anchor_ack, wiping, inflight, fault;
    logic [63:0] epoch, high_water, snapshot;
    wire reserve_req, commit_req, commit_bank, commit_occupied;
    wire [63:0] ticket;
    wire [31:0] commit_owner;
    wire media_req, media_write, media_bank, media_idle, media_done, media_error;
    wire [8:0] media_index;
    wire [127:0] media_wdata, media_rdata;
    wire core_ready;
    wire clear = wipe_all || fault || media_error;
    wire acquire = rst_n && retain_grant && !clear && !entropy_fail && !root_valid;
    assign storage_fault = fault || media_error;
    assign initializing = acquire || (rst_n && retain_grant && !core_ready && !inflight);
    assign entropy_ready = acquire || (root_valid && !clear && engine_ready);
    assign engine_valid = entropy_valid && root_valid && !clear;
    assign ready = core_ready && root_valid && !clear;
    assign saved = ready && occupied;
    assign wipe_done = wiping && wipe_all && core_ready && !root_valid && !occupied;

    // The high-water mark cannot roll back on a reboot or ownership change.
    // A cold configuration requires a fresh, independent wrapping key.
    always_ff @(posedge clk) begin
        if (!cold_n) high_water <= 0;
        else if (reserve_req && anchor_ack) high_water <= ticket;
        if (!cold_n || clear) begin
            root_key <= 0;
            words <= 0;
            root_valid <= 0;
            occupied <= 0;
            bank <= 0;
            epoch <= 0;
        end else begin
            if (acquire && entropy_valid) begin
                root_key <= {root_key[223:0],entropy_word};
                words <= words + 1'b1;
                if (&words) root_valid <= 1;
            end
            if (commit_req && anchor_ack) begin
                occupied <= commit_occupied;
                epoch <= ticket;
                bank <= commit_bank;
            end
        end
        wiping <= cold_n && clear;
        anchor_ack <= cold_n && rst_n && !clear && !anchor_ack && (reserve_req || commit_req);
        if (!cold_n || wipe_all) fault <= 0;
        else if (failed || (commit_req && commit_owner != 1)) fault <= 1;
        if (!cold_n || !rst_n || clear || finished || failed) begin
            inflight <= 0;
            snapshot <= 0;
        end else if (request && ready) begin
            inflight <= 1;
            snapshot <= epoch;
        end
    end

    quarc_key_fram media (
        .clk, .por_n(cold_n), .req(media_req), .write(media_write), .bank(media_bank),
        .index(media_index), .wdata(media_wdata), .idle(media_idle), .done(media_done),
        .fault(media_error), .rdata(media_rdata), .cs_n(fram_cs_n), .sck(fram_sck),
        .mosi(fram_mosi), .miso(fram_miso)
    );
    quarc_persistent_kue controller (
        .clk, .rst_n(cold_n && (clear ? wiping : rst_n)),
        .grant(retain_grant && !clear), .abort_op(1'b0), .request(request && ready),
        .op(operation), .rotate_i(1'b0), .owner(32'd1), .expected_epoch(inflight ? snapshot : epoch),
        .ready(core_ready), .usable, .done(finished), .error(failed),
        .entropy_fail, .ct_full, .engine_run(engine_rst_n), .engine_start(start),
        .gen(generating), .engine_wipe(wipe), .engine_done(done), .clean, .failed(abort_op),
        .pair_valid, .key_ready, .pair0, .pair1, .pair_ready, .key_valid, .key0, .key1,
        .pk_valid(), .session_valid(), .root_valid, .root_key, .anchor_valid(1'b1),
        .occupied, .bank, .saved_owner(32'd1), .epoch, .high_water,
        .reserve_req, .commit_req, .commit_bank, .commit_occupied, .ticket,
        .commit_owner, .anchor_ack, .anchor_error(1'b0),
        .media_req, .media_write, .media_bank, .media_index, .media_wdata,
        .media_idle, .media_done, .media_error, .media_rdata
    );
endmodule
`default_nettype wire
