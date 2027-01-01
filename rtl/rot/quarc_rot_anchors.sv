// SPDX-License-Identifier: CERN-OHL-P-2.0
// Optional protected sense interface. Keep the two signing identities
// fixed and remember observed retirements across warm resets and aborts.
`default_nettype none
`timescale 1ns/1ps
module quarc_rot_anchors (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    output wire sense_req_o,
    input wire sense_valid_i, sense_error_i, sealed_i,
    input wire [255:0] primary_i, backup_i,
    input wire [1:0] revoked_i,
    input wire [255:0] signer_i, recovery_signer_i,
    output wire trust_valid_o, fault_o,
    output wire key_allowed_o, recovery_key_allowed_o
);
    wire unused_pinned;
    wire [255:0] unused_primary, unused_backup;
    quarc_rot_anchor_reader reader (
        .pin_sealed_i(1'b0), .pinned(unused_pinned),
        .primary(unused_primary), .backup(unused_backup), .*
    );
endmodule

// Internal reader shared by the standalone wrapper and storage arbiter.
// Maintenance can observe a sealed pair before runtime starts. Capture it
// in the same cold-reset registers used for runtime identity comparisons.
/* verilator lint_off DECLFILENAME */
module quarc_rot_anchor_reader (
    input wire pin_sealed_i,
    output logic pinned,
    output logic [255:0] primary, backup,
    input wire clk_i, cold_ni, rst_ni, abort_i,
    output wire sense_req_o,
    input wire sense_valid_i, sense_error_i, sealed_i,
    input wire [255:0] primary_i, backup_i,
    input wire [1:0] revoked_i,
    input wire [255:0] signer_i, recovery_signer_i,
    output wire trust_valid_o, fault_o,
    output wire key_allowed_o, recovery_key_allowed_o
);
/* verilator lint_on DECLFILENAME */
    typedef enum logic [1:0] {Drain, Sense, Active, Fault} state_t;
    state_t state;
    logic [1:0] retired;
    wire live = cold_ni && rst_ni && !abort_i;
    wire valid_pair = sealed_i && primary_i != 0 && backup_i != 0 &&
                      !(&primary_i) && !(&backup_i) && primary_i != backup_i;
    wire same_pair = primary_i == primary && backup_i == backup;
    wire consistent = valid_pair && (!pinned || same_pair);
    wire usable = consistent && revoked_i != 2'b11 &&
                  (revoked_i & retired) == retired;
    wire changed = !sense_valid_i || !usable || revoked_i != retired;

    assign sense_req_o = live && (state == Sense || state == Active);
    assign fault_o = live && (state == Fault || sense_error_i ||
                     (state == Sense && sense_valid_i && !usable) ||
                     (state == Active && changed));
    assign trust_valid_o = live && state == Active && pinned && !fault_o;

    function automatic logic permitted(input logic [255:0] id, a, b, input logic [1:0] mask);
        permitted = (!mask[0] && id == a) || (!mask[1] && id == b);
    endfunction
    assign key_allowed_o = trust_valid_o && permitted(signer_i,primary,backup,retired);
    assign recovery_key_allowed_o = trust_valid_o && permitted(recovery_signer_i,primary,backup,retired);

    always_ff @(posedge clk_i) begin
        if (!cold_ni) begin
            pinned <= 0;
            primary <= 0;
            backup <= 0;
            retired <= 0;
        end else begin
            if (!pinned && sense_valid_i && !sense_error_i && sealed_i &&
                (pin_sealed_i || (sense_req_o && consistent))) begin
                pinned <= 1;
                primary <= primary_i;
                backup <= backup_i;
            end
            if (sense_req_o && sense_valid_i && !sense_error_i && consistent)
                retired <= retired | revoked_i;
        end

        if (!live) state <= Drain;
        else if (fault_o) state <= Fault;
        else case (state)
            Drain: if (!sense_valid_i) state <= Sense;
            Sense: if (sense_valid_i) state <= Active;
            Active: state <= Active;
            default: state <= Fault;
        endcase
    end

`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        if (past_valid && $past(cold_ni)) begin
            assert((retired & $past(retired)) == $past(retired));
            if (retired != $past(retired))
                assert($past(sense_req_o && sense_valid_i && !sense_error_i && sealed_i));
            if ($past(pinned)) assert(pinned && {primary,backup} == $past({primary,backup}));
        end
        if (past_valid && $past(fault_o) && live) assert(fault_o);
        if (trust_valid_o) begin
            assert(live && sense_req_o && sense_valid_i && !sense_error_i && sealed_i);
            assert(same_pair && valid_pair && revoked_i == retired && retired != 3);
            if (past_valid && !$past(trust_valid_o))
                assert($past(sense_req_o && sense_valid_i && !fault_o));
        end
        assert(key_allowed_o == (trust_valid_o &&
            ((signer_i == primary_i && !revoked_i[0]) || (signer_i == backup_i && !revoked_i[1]))));
        assert(recovery_key_allowed_o == (trust_valid_o &&
            ((recovery_signer_i == primary_i && !revoked_i[0]) ||
             (recovery_signer_i == backup_i && !revoked_i[1]))));
        cover(key_allowed_o && recovery_key_allowed_o && signer_i != recovery_signer_i);
        cover(trust_valid_o && retired == 1 && !key_allowed_o && recovery_key_allowed_o);
        cover(fault_o && pinned && retired == 1 && revoked_i == 0 && sense_valid_i);
    end
`endif
endmodule
`default_nettype wire
