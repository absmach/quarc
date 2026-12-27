// SPDX-License-Identifier: CERN-OHL-P-2.0
// One privileged transition from healthy recovery to the normal installer.
// The protected recovery source is outside the writable A/B address space.
`timescale 1ns/1ps
`default_nettype none
module quarc_rot_repair #(
    parameter integer TimeoutBits = 27
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire request_i, grant_i, protected_i, healthy_i,
    input wire [1:0] source_i,
    input wire [31:0] attempt_i, request_attempt_i,
    input wire slot_req_i, slot_write_i, slot_done_i, published_i,
    input wire [31:0] slot_addr_i, slot_rdata_i,
    output wire [31:0] slot_rdata_o, next_attempt_o,
    output wire session_o, flush_o, install_o, done_o, fault_o
);
    typedef enum logic [2:0] {Wait, Drain, Sense, Install, Done, Halt} state_t;
    state_t state;
    logic [31:0] next_attempt;
    logic [TimeoutBits-1:0] elapsed;
    wire live = cold_ni && rst_ni && !abort_i;
    wire trusted = grant_i && protected_i;
    wire authorized = trusted && healthy_i && source_i == 2 &&
                      attempt_i != 0 && attempt_i != 32'hffff_ffff &&
                      request_attempt_i == attempt_i;
    wire active = state == Sense || state == Install;
    wire invalid = !trusted || (request_i && state != Drain) || (active && &elapsed);
    assign session_o = state != Wait;
    assign fault_o = state == Halt || (session_o && (!live || invalid));
    assign flush_o = session_o && (state == Drain || fault_o);
    assign install_o = active && !flush_o;
    assign next_attempt_o = install_o || done_o ? next_attempt : 0;
    assign done_o = state == Done && !flush_o;

    // Only the first selector read can choose a deterministic repair target.
    // The slot controller must see the real data on publication readback.
    wire selector_read = slot_req_i && !slot_write_i && slot_addr_i == 0;
    wire invalid_selector = slot_rdata_i != 1 && slot_rdata_i != 2;
    assign slot_rdata_o = state == Sense && install_o && selector_read &&
                          invalid_selector ? 32'd1 : slot_rdata_i;

    always_ff @(posedge clk_i) begin
        if (!cold_ni) begin
            state <= Wait;
            next_attempt <= 0;
            elapsed <= 0;
        end else if (!live || (session_o && invalid)) state <= Halt;
        else begin
            if (active) elapsed <= elapsed + 1'b1;
            case (state)
                Wait: if (request_i) begin
                    if (authorized) begin
                        state <= Drain;
                        next_attempt <= attempt_i + 1;
                    end else state <= Halt;
                end
                Drain: state <= Sense;
                Sense: if (slot_done_i) begin
                    if (selector_read) state <= Install; else state <= Halt;
                end
                Install: if (published_i) state <= Done;
                Done: state <= Done;
                default: state <= Halt;
            endcase
        end
    end
`ifdef FORMAL
    logic past_valid = 0;
    logic sensed;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        if (!cold_ni) sensed <= 0;
        else if (state == Sense && install_o && slot_done_i && selector_read)
            sensed <= 1;
        if (past_valid) begin
            if (state == Sense || state == Drain || state == Wait) assert(!sensed);
            if (state == Install || state == Done) assert(sensed);
            if (state == Drain) begin
                assert($past(state == Wait && live && request_i && authorized));
                assert(next_attempt == $past(attempt_i) + 1);
            end
            if (state == Sense && $past(state) != Sense) assert($past(state == Drain));
            if (state == Install && $past(state) != Install)
                assert($past(state == Sense && install_o && selector_read && slot_done_i));
            if (state == Done && $past(state) != Done)
                assert($past(install_o && state == Install && published_i));
            if (active || state == Done) assert(next_attempt >= 2);
            if (install_o || done_o) assert(live && trusted && !fault_o && !flush_o);
            if (fault_o) assert(!install_o && !done_o && flush_o);
            if ($past(cold_ni && fault_o)) assert(state == Halt);
            if ($past(session_o && cold_ni)) assert(session_o);
            if ($past(active && install_o)) assert(elapsed == $past(elapsed) + 1'b1);
            if (slot_rdata_o != slot_rdata_i)
                assert(!sensed && selector_read && invalid_selector && install_o && slot_rdata_o == 1);
            cover(done_o);
            cover(install_o && slot_rdata_o != slot_rdata_i);
            cover(fault_o && active && &elapsed);
        end
    end
`endif
endmodule
`default_nettype wire
