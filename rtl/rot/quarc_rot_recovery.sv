// SPDX-License-Identifier: CERN-OHL-P-2.0
// Bind a trusted verifier's recovery result to one accepted boot attempt.
// The supervisor must preserve the locked image through publication.
`default_nettype none
`timescale 1ns/1ps
module quarc_rot_recovery (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire start_i, locked_i,
    input wire [31:0] attempt_i,
    input wire [1:0] candidate_source_i, recovery_source_i,
    input wire [255:0] recovery_image_i,
    input wire verdict_valid_i, signature_ok_i, key_allowed_i,
    input wire [31:0] verdict_attempt_i, version_i,
    input wire [1:0] verdict_source_i,
    input wire [255:0] verdict_image_i,
    output wire ready_o, recovery_ok_o, fault_o,
    output wire [31:0] recovery_version_o
);
    typedef enum logic [1:0] {Idle, Verify, Bound, Fault} phase_t;
    phase_t phase;
    logic [31:0] attempt, version;
    logic [1:0] source;
    logic [255:0] image;
    wire live = cold_ni && rst_ni && !abort_i;
    wire valid_start = locked_i && attempt_i != 0 && candidate_source_i != 3 &&
                       recovery_source_i != 3 && candidate_source_i != recovery_source_i;
    wire stable = locked_i && recovery_source_i == source && recovery_image_i == image;
    wire accepted = signature_ok_i && key_allowed_i && version_i != 0 &&
                    verdict_attempt_i == attempt && verdict_source_i == source &&
                    verdict_image_i == image;
    wire invalid = (start_i && (phase != Idle || !valid_start)) ||
                   (verdict_valid_i && phase != Verify) ||
                   ((phase == Verify || phase == Bound) && !stable);
    assign ready_o = live && phase == Verify && stable && !start_i;
    assign fault_o = live && (phase == Fault || invalid);
    assign recovery_ok_o = live && phase == Bound && !invalid;
    assign recovery_version_o = recovery_ok_o ? version : 0;

    always_ff @(posedge clk_i) begin
        if (!live) begin
            phase <= Idle;
            attempt <= 0;
            version <= 0;
            source <= 0;
            image <= 0;
        end else if (invalid) phase <= Fault;
        else case (phase)
            Idle: if (start_i) begin
                attempt <= attempt_i;
                source <= recovery_source_i;
                image <= recovery_image_i;
                phase <= Verify;
            end
            Verify: if (verdict_valid_i) begin
                if (accepted) begin
                    version <= version_i;
                    phase <= Bound;
                end else phase <= Fault;
            end
            Bound: phase <= Bound;
            default: phase <= Fault;
        endcase
    end
`ifdef FORMAL
    logic past_valid = 0;
    always @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!live);
        if (!live || fault_o) assert(!ready_o && !recovery_ok_o && recovery_version_o == 0);
        if (!cold_ni || !rst_ni || abort_i) assert(!ready_o && !recovery_ok_o && !fault_o);
        if (past_valid && $past(!cold_ni || !rst_ni || abort_i)) assert(phase == Idle);
        if (past_valid && live) begin
            if (ready_o || recovery_ok_o)
                assert(locked_i && recovery_source_i == source && recovery_image_i == image);
            if (phase == Verify && $past(phase) != Verify) begin
                assert($past(start_i && locked_i && attempt_i != 0));
                assert($past(candidate_source_i != 3 && recovery_source_i != 3 &&
                             candidate_source_i != recovery_source_i));
                assert({attempt,source,image} ==
                       $past({attempt_i,recovery_source_i,recovery_image_i}));
            end
            if (phase == Bound && $past(phase) != Bound) begin
                assert($past(verdict_valid_i && signature_ok_i && key_allowed_i && version_i != 0));
                assert($past({verdict_attempt_i,verdict_source_i,verdict_image_i}) ==
                       {attempt,source,image});
            end
            if (phase == Bound || (phase == Verify && $past(phase) == Verify))
                assert({attempt,source,image} == $past({attempt,source,image}));
            if ($past(fault_o)) assert(fault_o);
            if (phase == Bound) assert(version != 0 && attempt != 0 && source != 3);
            if (phase == Verify) assert(attempt != 0 && source != 3);
            if (recovery_ok_o) begin
                assert(stable && !verdict_valid_i && !start_i);
                if (!$past(recovery_ok_o)) begin
                    assert($past(ready_o && verdict_valid_i && accepted));
                    assert(recovery_version_o == $past(version_i));
                end else assert(recovery_version_o == $past(recovery_version_o));
            end
            cover(recovery_ok_o);
            cover(fault_o && $past(recovery_ok_o));
        end
    end
`endif
endmodule
`default_nettype wire
