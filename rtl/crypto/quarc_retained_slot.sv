// SPDX-License-Identifier: CERN-OHL-P-2.0
// One private ML-KEM slot. Two copies in FPGA RAM, retained across warm
// reset only. Inputs come from a trusted controller, never directly from MMIO.
`timescale 1ns/1ps
`default_nettype none
module quarc_retained_slot #(
    parameter integer Pairs = 544
) (
    input wire clk_i, cold_ni, rst_ni, wipe_i,
    output wire wipe_done_o,
    output logic storage_fault,
    input wire req_i, grant_i,
    input wire [1:0] op_i, // 0 restore, 1 stage and publish, 2 retire
    input wire [31:0] owner_i, epoch_i,
    output wire ready_o, valid_o,
    output wire [31:0] epoch_o,
    output logic done_o, error_o,
    input wire in_valid_i,
    output wire in_ready_o,
    input wire [31:0] in0_i, in1_i,
    // Separate decision after the last input pair and engine cleanup.
    input wire publish_i, abort_i,
    output wire staged_o,
    output wire out_valid_o,
    input wire out_ready_i,
    output wire [31:0] out0_o, out1_o
);
    localparam integer Width = $clog2(Pairs);
    localparam integer Depth = 2 * Pairs;
    localparam logic [1:0] Restore = 0, Store = 1, Retire = 2;
    typedef enum logic [3:0] {Scrub, Verify, Final, Idle, Receive, Staged, Fetch, Send, Wiped} state_t;
    state_t state;
    logic active, occupied, second;
    logic [31:0] owner, epoch, candidate;
    logic [Width-1:0] idx;
    wire last = idx == Width'(Pairs-1);
    wire live = cold_ni && rst_ni && !wipe_i && !storage_fault;
    wire authorized = live && grant_i && !abort_i && epoch_i == epoch;
    wire continuing = authorized && owner_i == candidate;
    wire full = &epoch;
    wire reading = state == Fetch || state == Send;
    wire cleaning = state == Scrub || state == Verify || state == Final;
    wire bank = (reading || (cleaning && second)) ? active : !active;
    wire [$clog2(Depth)-1:0] addr = $clog2(Depth)'(bank * Pairs + idx);
    wire scrub = cold_ni && rst_ni && state == Scrub;
    wire write_en = scrub || (in_valid_i && in_ready_o);
    wire read_en = (cold_ni && rst_ni && state == Verify) ||
                   (continuing && (state == Fetch || (state == Send && !out_ready_i)));
    wire [31:0] q0, q1;
    // Check the previous synchronous response, including the final pair.
    wire checking = (state == Verify && idx != 0) || state == Final;
    wire mismatch = checking && (|q0 || |q1);
    always_ff @(posedge clk_i) begin
        if (!cold_ni) storage_fault <= 0;
        else if (mismatch) storage_fault <= 1;
    end
    keystore #(.Depth(Depth)) share0 (
        .clk(clk_i), .read_en, .write_en, .addr,
        .wdata(scrub ? 32'b0 : in0_i), .rdata(q0));
    keystore #(.Depth(Depth)) share1 (
        .clk(clk_i), .read_en, .write_en, .addr,
        .wdata(scrub ? 32'b0 : in1_i), .rdata(q1));

    assign ready_o = live && state == Idle;
    assign valid_o = ready_o && occupied;
    assign epoch_o = epoch;
    assign wipe_done_o = cold_ni && rst_ni && wipe_i && !storage_fault && state == Wiped;
    assign in_ready_o = continuing && state == Receive;
    assign staged_o = continuing && state == Staged;
    assign out_valid_o = continuing && state == Send;
    assign out0_o = out_valid_o ? q0 : 0;
    assign out1_o = out_valid_o ? q1 : 0;

    // Retained metadata. Invalidate even if a wipe overlaps warm reset.
    always_ff @(posedge clk_i) begin
        if (!cold_ni) begin
            active <= 0;
            occupied <= 0;
            epoch <= 0;
            owner <= 0;
        end else if (wipe_i || storage_fault || (ready_o && req_i && authorized &&
                     occupied && owner_i == owner && op_i == Retire)) begin
            if (occupied && !full) epoch <= epoch + 1'b1;
            occupied <= 0;
            owner <= 0;
        end else if (staged_o && publish_i) begin
            active <= !active;
            occupied <= 1;
            owner <= candidate;
            epoch <= epoch + 1'b1;
        end
    end

    // A restart always cleans the unpublished bank. Empty slots clean both.
    always_ff @(posedge clk_i) begin
        done_o <= 0;
        error_o <= 0;
        if (!cold_ni || !rst_ni || (wipe_i && !cleaning && state != Wiped)) begin
            state <= Scrub;
            idx <= 0;
            second <= 0;
            candidate <= 0;
        end else if ((reading || state == Receive || state == Staged) && !continuing) begin
            state <= Scrub;
            idx <= 0;
            error_o <= 1;
        end else case (state)
            Scrub, Verify: begin
                if (!last) idx <= idx + 1'b1;
                else begin
                    idx <= 0;
                    if (state == Scrub) state <= Verify;
                    else state <= Final;
                end
            end
            Final: begin
                // Finish both copies even when the first readback fails.
                if (!second && (!occupied || wipe_i || storage_fault || mismatch)) begin
                    second <= 1;
                    state <= Scrub;
                end else begin
                    second <= 0;
                    if (wipe_i) state <= Wiped;
                    else state <= Idle;
                end
            end
            Wiped: if (!wipe_i) state <= Idle;
            Idle: if (req_i) begin
                candidate <= owner_i;
                if (!authorized || (occupied && owner_i != owner)) error_o <= 1;
                else if (op_i == Store && !full) state <= Receive;
                else if (op_i == Restore && occupied) state <= Fetch;
                else if (op_i == Retire && occupied) begin
                    state <= Scrub;
                    done_o <= 1;
                end else error_o <= 1;
            end
            Receive: if (in_valid_i) begin
                if (last) begin
                    idx <= 0;
                    state <= Staged;
                end else idx <= idx + 1'b1;
            end
            Staged: if (publish_i) begin
                done_o <= 1;
                state <= Scrub;
            end
            Fetch: state <= Send;
            Send: if (out_ready_i) begin
                if (last) begin
                    idx <= 0;
                    done_o <= 1;
                    state <= Idle;
                end else begin
                    idx <= idx + 1'b1;
                    state <= Fetch;
                end
            end
            default: begin
                state <= Scrub;
                idx <= 0;
                second <= 0;
            end
        endcase
    end
endmodule
`default_nettype wire
