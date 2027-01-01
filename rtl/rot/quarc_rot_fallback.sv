// SPDX-License-Identifier: CERN-OHL-P-2.0
// Cold-boot supervisor. One preferred attempt and at most one independent
// recovery attempt. No authority to commit, write media or enable execution.
`timescale 1ns/1ps
`default_nettype none
module quarc_rot_fallback #(
    parameter integer TimeoutBits = 26
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire slot_ready_i, slot_fault_i, image_fault_i, policy_fault_i,
    input wire ready_i, trial_i,
    input wire [1:0] source_i,
    input wire [3:0] failure_i,
    output wire slot_start_o, rescue_start_o, rescue_o, start_o,
    output wire [31:0] attempt_o,
    output wire flush_o, halt_o
);
    typedef enum logic [2:0] {Sense, Issue, Load, Verify, Flush, Rescue, Running, Halt} state_t;
    state_t state;
    logic rescue;
    logic [TimeoutBits-1:0] elapsed;
    wire live = cold_ni && rst_ni && !abort_i;
    wire expired = &elapsed;
    wire media_error = !rescue && slot_fault_i;
    wire wrong_source = rescue ? source_i != 2 : source_i >= 2;
    wire usable = live && !expired && !policy_fault_i && !image_fault_i &&
                  !media_error && failure_i == 0;
    // Do not feed the slot decoder's combinational ready/fault back to start.
    assign slot_start_o = live && state == Issue && !expired &&
                          !policy_fault_i && !image_fault_i && failure_i == 0;
    assign rescue_start_o = usable && state == Rescue;
    assign start_o = usable && state == Load && ready_i && !wrong_source;
    assign rescue_o = rescue;
    assign attempt_o = rescue ? 2 : 1;
    assign halt_o = state == Halt;
    assign flush_o = !live || state == Flush || halt_o;

    always_ff @(posedge clk_i) begin
        if (!cold_ni) begin
            state <= Sense;
            rescue <= 0;
            elapsed <= 0;
        end else if (!live || state == Halt) state <= Halt;
        else if (state == Flush) begin
            // Drain all clients for one full cycle before reloading policy.
            state <= Rescue;
            elapsed <= 0;
            rescue <= 1;
        end else if (state == Running) begin
            if (policy_fault_i || image_fault_i || media_error || failure_i != 0)
                state <= Halt;
        end else if (expired || policy_fault_i || image_fault_i) state <= Halt;
        else if (failure_i != 0) begin
            if (!rescue && state == Verify && failure_i == 6) state <= Flush;
            else state <= Halt;
        end else if (media_error) begin
            if (state == Sense || state == Issue || state == Load) state <= Flush;
            else state <= Halt;
        end else begin
            elapsed <= elapsed + 1'b1;
            case (state)
                Sense: if (slot_ready_i) state <= Issue;
                Issue: state <= Load;
                Rescue: state <= Load;
                Load: if (ready_i) begin
                    if (wrong_source) state <= Halt;
                    else state <= Verify;
                end
                Verify: if (trial_i) state <= Running;
                default: state <= Halt;
            endcase
        end
    end
`ifdef FORMAL
    logic past_valid = 0;
    logic launched;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        if (!cold_ni || state == Flush) launched <= 0;
        else if (start_o) launched <= 1;
        if (past_valid) begin
            if (flush_o) assert(!(start_o || slot_start_o || rescue_start_o));
            if (rescue) assert(state != Sense && state != Issue && state != Flush);
            if (state == Rescue) assert(rescue);
            if (state == Load || state == Sense || state == Issue || state == Rescue)
                assert(!launched);
            if (state == Verify || state == Running) assert(launched);
            if (start_o) begin
                assert(!launched && ready_i && !expired && !policy_fault_i && !image_fault_i);
                assert(rescue ? source_i == 2 && attempt_o == 2 :
                                source_i < 2 && attempt_o == 1);
            end
            if (rescue_start_o) assert(rescue && $past(state == Flush && live));
            if (slot_start_o) assert(!rescue && $past(slot_ready_i && state == Sense));
            if ($past(cold_ni && state == Halt)) assert(halt_o);
            if ($past(cold_ni && rescue)) assert(rescue);
            if ($past(cold_ni && (!rst_ni || abort_i))) assert(halt_o);
            if ($past(live && state != Running && state != Flush &&
                      (expired || policy_fault_i || image_fault_i))) assert(halt_o);
            if (state == Flush) begin
                assert($past(live && !rescue && !expired && !policy_fault_i && !image_fault_i));
                assert($past((state == Verify && failure_i == 6) ||
                    ((state == Sense || state == Issue || state == Load) &&
                     slot_fault_i && failure_i == 0)));
            end
            if ($past(live && !rescue && !expired && !policy_fault_i && !image_fault_i && slot_fault_i &&
                      failure_i == 0 && (state == Sense || state == Issue || state == Load)))
                assert(state == Flush);
            if ($past(live && state == Running && (policy_fault_i || image_fault_i || failure_i != 0 ||
                      (!rescue && slot_fault_i)))) assert(halt_o);
            if ($past(live && state == Running)) assert(state == Running || halt_o);
            cover(state == Running && rescue);
            cover(state == Running && !rescue);
            cover(halt_o && rescue);
            cover(expired && state == Sense);
        end
    end
`endif
endmodule
`default_nettype wire
