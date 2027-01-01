// SPDX-License-Identifier: CERN-OHL-P-2.0
// Runtime-only Locked profile. An independent append-only OTP floor log
// selects the active F-RAM bank. Slot 0 is provisioned with bank A.
`timescale 1ns/1ps
`default_nettype none
module quarc_policy_counter #(
    parameter integer SlotBits = 4
) (
    input wire clk_i, cold_ni, rst_ni, abort_i, por_ni,
    input wire access_i, program_i,
    input wire req_i, write_i,
    input wire [2:0] addr_i,
    input wire [31:0] wdata_i,
    output wire idle_o, done_o, error_o, full_o,
    output wire [31:0] rdata_o,
    output wire otp_start_o, otp_program_o,
    output wire [SlotBits-1:0] otp_slot_o,
    output wire [63:0] otp_data_o,
    input wire otp_quiet_i, otp_done_i, otp_error_i,
    input wire [63:0] otp_data_i,
    output wire cs_no, sck_o, mosi_o,
    input wire miso_i
);
    typedef enum logic [3:0] {Drain, Scan, Sense, Select, SelectReply, Load, Stage, Verify,
        Publish, Burn, Check, Readback, Ack, Failed} phase_t;
    phase_t phase;
    logic [SlotBits-1:0] slot, vacant;
    logic gap, bank, full;
    logic [31:0] floor_q, candidate;
    logic [1:0] word_idx;
    wire live = cold_ni && rst_ni && !abort_i;
    wire media_idle, media_done, media_error, launch, prog, quiet, complete, fault;
    wire [31:0] rd;
    wire [2:0] index;
    wire [41:0] code, result;
    wire scanning = phase == Scan || phase == Sense;
    wire awaiting = phase == Sense || phase == Burn || phase == Readback;
    wire committing = phase == Publish || phase == Burn || phase == Check ||
                      phase == Readback || phase == Ack;
    wire [31:0] selector = bank ? 32'd1 : 32'd2;
    wire commit_req = req_i && write_i && addr_i == 6 && wdata_i == (selector ^ 3);
    wire [31:0] sensed = otp_data_i[31:0];
    wire blank = otp_data_i == 0;
    wire valid_slot = !gap && sensed > floor_q && otp_data_i[63:32] == ~sensed;
    wire transfer = phase == Load || phase == Stage || phase == Verify;
    wire target = phase == Load ? bank : !bank;
    wire [2:0] address = (target ? 3'd3 : 3'd0) + {1'b0,word_idx};
    wire [31:0] version = phase == Load ? floor_q : candidate;
    wire [33:0] record = {2'd2,version};
    wire [67:0] encoded = {~record,record};
    wire [31:0] expected = word_idx == 0 ? encoded[31:0] :
                           word_idx == 1 ? encoded[63:32] : {28'b0,encoded[67:64]};
    wire legal = addr_i == address && write_i == (phase == Stage) &&
                 (!write_i || (!full && program_i &&
                    (word_idx == 0 ? wdata_i > floor_q : wdata_i == expected)));
    wire media_req = live && !error_o && transfer && req_i && legal;
    wire selected = phase == Select && req_i && addr_i == 6 && !write_i;
    wire checked = transfer && media_done && (phase == Stage || rd == expected);

    assign error_o = live && (phase == Failed || !por_ni || !access_i || media_error ||
                     otp_error_i || (otp_done_i && !awaiting && phase != Drain) ||
                     (committing && !program_i));
    assign idle_o = live && !error_o && phase == Select;
    assign full_o = live && !error_o && full;
    assign done_o = live && !error_o && (phase == SelectReply || checked || phase == Ack);
    assign rdata_o = !done_o ? 0 : phase == SelectReply ? selector : rd;
    assign otp_start_o = live && !error_o && otp_quiet_i && !otp_done_i &&
                         (phase == Scan || (commit_req && (phase == Check ||
                          (phase == Publish && !full && candidate > floor_q))));
    assign otp_program_o = otp_start_o && phase == Publish;
    assign otp_slot_o = scanning ? slot : vacant;
    assign otp_data_o = otp_program_o ? {~candidate,candidate} : 0;

`ifdef COUNTER_PROOF
    // Abstract the independently tested serial transport. Replies and
    // contents are unconstrained, including corrupt data and failures.
    assign media_idle = $anyseq;
    assign media_done = $anyseq;
    assign media_error = $anyseq;
    assign rd = $anyseq;
    logic past_valid = 0;
    always @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!live);
        if (!live || error_o) assert(!(otp_start_o || media_req || done_o || idle_o));
        if (past_valid) begin
            assert(word_idx <= 2);
            if (committing) assert(!full && candidate > floor_q);
            if (phase == Verify || (phase == Stage && word_idx != 0))
                assert(!full && candidate > floor_q);
            if (phase == Drain) assert(slot == 0 && !gap && !full);
            if ($past(error_o)) assert(phase == Failed);
            if (!$past(live)) assert(phase == Drain);
            if (otp_program_o) begin
                assert(program_i && access_i && otp_quiet_i && commit_req && !full);
                assert(req_i && write_i && addr_i == 6 && wdata_i == (bank ? 2 : 1));
                assert(candidate > floor_q && otp_data_o == {~candidate,candidate});
                assert(otp_slot_o != 0 && otp_slot_o[0] != bank);
            end
            if (media_req && write_i) begin
                assert(program_i && phase == Stage && !full);
                assert(addr_i < 6 && (addr_i < 3) == bank);
            end
            if (phase == Sense || phase == Scan) begin
                if (gap) assert(vacant != 0 && vacant[0] != bank && vacant < slot);
                else if (slot != 0) assert(slot[0] != bank);
            end
            if (!scanning && phase != Drain && phase != Failed && !full)
                assert(vacant != 0 && vacant[0] != bank);
            if (phase == Publish && !$past(phase == Publish))
                assert($past(phase == Verify && word_idx == 2 && checked && media_req));
            if (phase == Ack)
                assert($past(phase == Readback && otp_done_i && otp_data_i == {~candidate,candidate}));
            if ($past(live && !scanning && phase != Drain) && floor_q != $past(floor_q))
                assert($past(phase == Ack) && floor_q > $past(floor_q));
            if (done_o && phase == Load) assert(rdata_o == expected);
            cover(done_o && phase == Ack && bank == 0);
            cover(done_o && phase == Ack && bank == 1);
        end
    end
`else
    quarc_policy_media media (
        .req_i(media_req),.idle_o(media_idle),.done_o(media_done),.error_o(media_error),
        .rdata_o(rd),.start_o(launch),.program_o(prog),.index_o(index),.code_o(code),
        .quiet_i(quiet),.complete_i(complete),.fault_i(fault),.code_i(result),.*
    );
    quarc_policy_fram fram (
        .start_i(launch),.program_i(prog),.index_i(index),.code_i(code),
        .quiet_o(quiet),.complete_o(complete),.fault_o(fault),.code_o(result),.*
    );

`endif
    always_ff @(posedge clk_i) begin
        if (!live) begin
            phase <= Drain;
            slot <= 0;
            vacant <= 0;
            gap <= 0;
            full <= 0;
            bank <= 0;
            floor_q <= 0;
            candidate <= 0;
            word_idx <= 0;
        end else if (error_o || (committing && phase != Publish && !commit_req))
            phase <= Failed;
        else case (phase)
            Drain: if (media_idle && otp_quiet_i && !otp_done_i) phase <= Scan;
            Scan: if (otp_start_o) phase <= Sense;
            Sense: if (otp_done_i) begin
                if ((blank && slot == 0) || (!blank && !valid_slot)) phase <= Failed;
                else begin
                    if (!blank) begin
                        bank <= slot[0];
                        floor_q <= sensed;
                    end else if (!gap) begin
                        vacant <= slot;
                        gap <= 1;
                    end
                    if (&slot) begin
                        full <= !gap && !blank;
                        phase <= Select;
                    end else begin
                        slot <= slot + 1'b1;
                        phase <= Scan;
                    end
                end
            end
            Select: if (selected) phase <= SelectReply; else if (req_i) phase <= Failed;
            SelectReply: if (req_i && addr_i == 6 && !write_i) phase <= Load;
                         else phase <= Failed;
            Load, Stage, Verify: if (req_i && !legal) phase <= Failed;
                else if (media_done) begin
                    if (!checked || !media_req) phase <= Failed;
                    else begin
                        if (phase == Stage && word_idx == 0) candidate <= wdata_i;
                        if (word_idx != 2) word_idx <= word_idx + 1'b1;
                        else begin
                            word_idx <= 0;
                            if (phase == Load) phase <= Stage;
                            else if (phase == Stage) phase <= Verify;
                            else phase <= Publish;
                        end
                    end
                end
            Publish: if (req_i && !commit_req) phase <= Failed;
                     else if (otp_start_o) phase <= Burn;
            Burn: if (otp_done_i) phase <= Check;
            Check: if (otp_start_o) phase <= Readback;
            Readback: if (otp_done_i) begin
                if (otp_data_i == {~candidate,candidate}) phase <= Ack;
                else phase <= Failed;
            end
            Ack: begin
                bank <= !bank;
                floor_q <= candidate;
                full <= &vacant;
                if (!(&vacant)) vacant <= vacant + 1'b1;
                phase <= Select;
            end
            default: phase <= Failed;
        endcase
    end
endmodule
`default_nettype wire
