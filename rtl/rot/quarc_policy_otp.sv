// SPDX-License-Identifier: CERN-OHL-P-2.0
// Runtime adapter for the Locked policy counter. Slot zero is factory-only.
// The macro must retain accepted operations and signal quiet after draining.
`timescale 1ns/1ps
`default_nettype none
module quarc_policy_otp #(
    parameter integer SlotBits = 4,
    parameter integer TimeoutBits = 16
) (
    input wire clk_i, por_ni, client_live_i, access_i, program_i,
    input wire start_i, write_i,
    input wire [SlotBits-1:0] slot_i,
    input wire [63:0] data_i,
    output wire quiet_o, done_o, error_o,
    output wire [63:0] data_o,
    output wire macro_start_o, macro_write_o,
    output wire [SlotBits-1:0] macro_slot_o,
    output wire [63:0] macro_data_o,
    input wire macro_quiet_i, macro_done_i, macro_error_i,
    input wire [63:0] macro_data_i
);
    typedef enum logic [3:0] {Drain, Idle, Read, Sense, Program, Burn,
                              Verify, Check, Reply, Failed} phase_t;
    phase_t phase;
    logic [SlotBits-1:0] slot;
    logic [63:0] payload, result;
    logic writing;
    logic [TimeoutBits-1:0] elapsed;
    wire active = phase != Idle && phase != Drain && phase != Failed;
    wire awaiting = phase == Sense || phase == Burn || phase == Check;
    wire available = macro_quiet_i && !macro_done_i;
    wire invalid = slot_i == 0 || data_i[31:0] == 0 || data_i[63:32] != ~data_i[31:0];
    wire live = por_ni && client_live_i;
    // Keep start_i out of the combinational response path. The counter
    // qualifies start with quiet_o and error_o in the same cycle.
    assign error_o = por_ni && (phase == Failed || macro_error_i ||
        (client_live_i && (!access_i || (active && writing && !program_i) ||
        (phase != Drain && macro_done_i && !awaiting) ||
        ((phase != Idle || !available) && (&elapsed)))));
    assign quiet_o = live && !error_o && phase == Idle && available;
    assign done_o = live && !error_o && phase == Reply;
    assign data_o = done_o ? result : 0;
    assign macro_start_o = live && !error_o && available && !start_i &&
                           (phase == Read || phase == Program || phase == Verify);
    assign macro_write_o = macro_start_o && phase == Program;
    assign macro_slot_o = macro_start_o ? slot : 0;
    assign macro_data_o = macro_write_o ? payload : 0;

    always_ff @(posedge clk_i) begin
        if (!live || (phase == Idle && available) || phase == Failed) elapsed <= 0;
        else elapsed <= elapsed + 1'b1;
        if (!por_ni) phase <= Drain;
        else if (error_o) phase <= Failed;
        else if (!client_live_i) phase <= Drain;
        else if (start_i && !quiet_o) phase <= Failed;
        else case (phase)
            Drain: if (available) phase <= Idle;
            Idle: if (start_i) begin
                slot <= slot_i;
                payload <= data_i;
                writing <= write_i;
                if (write_i && (!program_i || invalid)) phase <= Failed; else phase <= Read;
            end
            Read: if (macro_start_o) phase <= Sense;
            Sense: if (macro_done_i) begin
                if (writing) begin
                    if (macro_data_i == 0) phase <= Program; else phase <= Failed;
                end
                else begin result <= macro_data_i; phase <= Reply; end
            end
            Program: if (macro_start_o) phase <= Burn;
            Burn: if (macro_done_i) phase <= Verify;
            Verify: if (macro_start_o) phase <= Check;
            Check: if (macro_done_i) begin
                result <= macro_data_i;
                if (macro_data_i == payload) phase <= Reply; else phase <= Failed;
            end
            Reply: phase <= Idle;
            default: phase <= Failed;
        endcase
    end
`ifdef FORMAL
    logic past_valid = 0;
    always @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!por_ni);
        if (!live || error_o) assert(!(macro_start_o || quiet_o || done_o));
        if (!done_o) assert(data_o == 0);
        if (past_valid) begin
            if ($past(!por_ni)) assert(phase == Drain);
            if ($past(error_o)) assert(phase == Failed);
            if ($past(!client_live_i)) assert(phase == Drain || phase == Failed);
            if ($past(!live || (phase == Idle && available))) assert(elapsed == 0);
            if ($past(live && phase != Idle && phase != Failed)) begin
                if ($past(&elapsed)) assert(phase == Failed);
                else if (live && phase != Failed) assert(elapsed == $past(elapsed) + 1'b1);
            end
            if (active && writing)
                assert(slot != 0 && payload[31:0] != 0 && payload[63:32] == ~payload[31:0]);
            if (phase == Program || phase == Burn || phase == Verify || phase == Check)
                assert(writing);
            if (active && $past(active))
                assert({slot,payload,writing} == $past({slot,payload,writing}));
            if (phase == Read && !$past(active))
                assert($past(quiet_o && start_i) &&
                       {slot,payload,writing} == $past({slot_i,data_i,write_i}));
            if (phase == Program && !$past(phase == Program))
                assert($past(phase == Sense && macro_done_i && macro_data_i == 0));
            if (macro_write_o)
                assert(access_i && program_i && macro_start_o && available &&
                       macro_slot_o == slot && macro_data_o == payload && writing);
            if (phase == Burn && !$past(phase == Burn)) assert($past(macro_write_o));
            if (phase == Verify && !$past(phase == Verify))
                assert($past(phase == Burn && macro_done_i));
            if (phase == Check && !$past(phase == Check))
                assert($past(phase == Verify && macro_start_o && !macro_write_o));
            if (done_o) begin
                assert($past(macro_done_i) && data_o == $past(macro_data_i));
                if (writing) assert($past(phase == Check) && data_o == payload);
                else assert($past(phase == Sense));
            end
            cover(done_o && writing);
            cover(done_o && !writing);
            cover(phase == Failed && $past(phase == Check && macro_done_i && macro_data_i != payload));
        end
    end
`endif
endmodule
`default_nettype wire
