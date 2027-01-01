// SPDX-License-Identifier: CERN-OHL-P-2.0
// Private write interlock. Freeze both slots and the selector before staging.
`timescale 1ns/1ps
`default_nettype none
module quarc_rot_freeze (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire freeze_i, media_idle_i, media_error_i,
    input wire [31:0] media_epoch_i,
    input wire [2:0] write_i,
    output wire [2:0] write_o,
    input wire [1:0] verified_retire_i,
    input wire done_i, fault_i,
    output wire protected_o, capture_o, grant_o, failed_o,
    output wire [1:0] retire_o
);
    typedef enum logic [2:0] {Drain, Open, Frozen, Granted, Complete, Halt} state_t;
    state_t state;
    logic [31:0] epoch;
    logic [1:0] target;
    wire live = cold_ni && rst_ni && !abort_i;
    wire quiet = media_idle_i && !media_error_i && write_i == 0;
    wire stable_media = live && !fault_i && quiet && !freeze_i && media_epoch_i == epoch;
    wire verdict = verified_retire_i == 1 || verified_retire_i == 2;
    assign write_o = live && state == Open && !freeze_i && !media_error_i && !fault_i ? write_i : 0;
    assign protected_o = stable_media && (state == Frozen || state == Granted);
    assign capture_o = protected_o && state == Frozen && verdict;
    assign grant_o = capture_o || (protected_o && state == Granted && verified_retire_i == 0);
    assign retire_o = capture_o ? verified_retire_i : grant_o ? target : 0;
    assign failed_o = live && state == Halt;

    always_ff @(posedge clk_i) begin
        if (!live) state <= Drain;
        else if (media_error_i || fault_i) state <= Halt;
        else case (state)
            Drain: if (!freeze_i && quiet && !done_i && verified_retire_i == 0) state <= Open;
            Open: if (verified_retire_i != 0 || done_i) state <= Halt;
                  else if (freeze_i) begin
                      epoch <= media_epoch_i;
                      if (quiet) state <= Frozen; else state <= Halt;
                  end
            Frozen: if (!stable_media || done_i || &verified_retire_i) state <= Halt;
                    else if (capture_o) begin
                        target <= verified_retire_i;
                        state <= Granted;
                    end
            Granted: if (!grant_o) state <= Halt;
                     else if (done_i) state <= Complete;
            Complete: state <= Complete;
            default: state <= Halt;
        endcase
    end

`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        if (past_valid) begin
            if (|write_o) assert(live && state == Open && write_o == write_i && !freeze_i);
            if (state == Frozen || state == Granted || state == Complete || state == Halt)
                assert(write_o == 0);
            if (state == Frozen && $past(state) != Frozen)
                assert($past(state == Open && live && freeze_i && quiet) && epoch == $past(media_epoch_i));
            if (state == Granted) begin
                assert(target == 1 || target == 2);
                if ($past(state) != Granted)
                    assert($past(capture_o) && target == $past(verified_retire_i));
                else assert($past(grant_o && !done_i) && target == $past(target));
            end
            if (state == Granted || (state == Frozen && $past(state) == Frozen))
                assert(epoch == $past(epoch));
            if (grant_o) begin
                assert(protected_o && quiet && media_epoch_i == epoch && !fault_i);
                assert(capture_o ? (verdict && retire_o == verified_retire_i) :
                       (state == Granted && retire_o == target && verified_retire_i == 0));
            end else assert(retire_o == 0);
            if (!cold_ni || !rst_ni || abort_i)
                assert(!(|write_o || protected_o || capture_o || grant_o || failed_o));
            assert(failed_o == (cold_ni && rst_ni && !abort_i && state == Halt));
            if (state == Open && $past(state) != Open)
                assert($past(!freeze_i && quiet && !done_i && verified_retire_i == 0));
            if ($past(live && state == Open && (done_i || verified_retire_i != 0)))
                assert(state == Halt);
            if ($past(live && state == Frozen && (done_i || &verified_retire_i)))
                assert(state == Halt);
            if ($past(live && (media_error_i || fault_i))) assert(state == Halt);
            if ($past(!live)) assert(state == Drain);
            if ($past(live && (state == Halt || state == Complete)))
                assert(state == Halt || state == Complete);
            cover(grant_o && done_i && state == Granted);
            cover(state == Halt && $past(state == Granted && |write_i));
        end
    end
`endif
endmodule
`default_nettype wire
