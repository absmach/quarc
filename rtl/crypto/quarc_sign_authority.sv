// SPDX-License-Identifier: CERN-OHL-P-2.0
// Cold-domain binding for one sealed authority and one boot nonce.
// A trusted platform supplies the nonce once per cold boot, before use.
`timescale 1ns/1ps
`default_nettype none
module quarc_sign_authority (
    input wire clk, cold_n, eligible, access_i,
    input wire sealed_i, revoke_i,
    input wire [31:0] owner_i,
    input wire [255:0] anchor_i,
    input wire [191:0] nonce_i,
    output wire grant_o, fault_o,
    output wire [255:0] binding_o, challenge_o
);
    logic pinned, retired, armed, active;
    logic [31:0] owner;
    logic [255:0] anchor;
    logic [191:0] nonce;
    logic [63:0] issued;
    wire intact = sealed_i && |owner_i && |anchor_i && !(&anchor_i) && |nonce_i;
    wire changed = owner != owner_i || anchor != anchor_i || nonce != nonce_i;
    wire invalid = revoke_i || retired || !intact || (pinned && changed);
    wire allowed = cold_n && pinned && !invalid && eligible;

    assign grant_o = allowed && active && access_i;
    // Keep the registered binding private. The supervisor checks grant
    // separately so revocation need not traverse a 256-bit comparison.
    assign binding_o = {nonce,issued};
    assign challenge_o = grant_o ? binding_o : 0;
    assign fault_o = cold_n && (retired || revoke_i || (pinned && invalid) ||
                     (access_i && !grant_o && (!armed || !allowed || &issued)));

    always_ff @(posedge clk) begin
        if (!cold_n) begin
            pinned <= 0; retired <= 0; armed <= 0; active <= 0;
            issued <= 0; owner <= 0; anchor <= 0; nonce <= 0;
        end else begin
            if (revoke_i || (pinned && invalid)) retired <= 1;
            if (!pinned && !retired && !invalid) begin
                pinned <= 1; owner <= owner_i; anchor <= anchor_i; nonce <= nonce_i;
            end
            // Burn the number before publishing it. A denied or interrupted
            // grant cannot resume when eligibility returns with access high.
            armed <= !access_i;
            if (!access_i || !allowed) active <= 0;
            else if (armed && !(&issued)) begin
                issued <= issued + 1'b1;
                active <= 1;
            end
        end
    end

`ifdef FORMAL
    logic past_valid = 0;
    always @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_n);
        else begin
            assert(!(active && armed));
            assert(!grant_o || binding_o == challenge_o);
            if (grant_o) begin
                assert(cold_n && eligible && access_i && !fault_o && !revoke_i);
                assert(sealed_i && anchor == anchor_i && owner == owner_i && nonce == nonce_i);
                assert(issued != 0 && challenge_o == {nonce_i,issued});
                if (!$past(grant_o)) assert(issued > $past(issued));
                else assert(challenge_o == $past(challenge_o));
            end else assert(challenge_o == 0);
            if ($past(cold_n)) begin
                assert(issued >= $past(issued));
                if ($past(pinned)) begin
                    assert(pinned && {owner,anchor,nonce} == $past({owner,anchor,nonce}));
                    if ($past(invalid)) assert(retired);
                end
                if ($past(retired || revoke_i)) assert(retired);
                if ($past(access_i && !allowed)) assert(!grant_o);
            end else assert(!grant_o && !issued && !pinned);
            cover(grant_o && issued == 2);
            cover(retired && $past(grant_o,2));
        end
    end
`endif
endmodule
`default_nettype wire
