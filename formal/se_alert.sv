// SPDX-License-Identifier: Apache-2.0
`default_nettype none
module se_alert (
    input wire clk, por_n, authorized, eligible, owner_valid,
    input wire platform_fault, entropy_fault, signer_fault,
    input wire ram_clean, rma, retire_allowed, storage_ack, storage_fault,
    input wire [4:0] clean
);
    wire hold, grant, cleanup_done, fatal, escalated, storage_req, storage_retire;
    quarc_se_alert #(.TimeoutBits(3)) dut (.*);
    logic past_valid=0, acknowledged;
    logic [8:0] missing;
    always @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!por_n);
        if (!por_n) missing <= 0;
        else missing <= {missing[7:0],hold && !(ram_clean && &clean)};
        // Require two acknowledged request cycles during this hold
        // and for this scope, independent of the internal state encoding.
        if (!por_n || !hold || storage_fault || rma != $past(rma) ||
            (rma && !retire_allowed) || (storage_req && !$past(storage_req)))
            acknowledged <= 0;
        else if (storage_req && storage_ack && $past(storage_req && storage_ack))
            acknowledged <= 1;
        if (past_valid) begin
            if (por_n && !hold && $past(hold)) assert($past(cleanup_done && !fatal && !rma));
            if (storage_req) begin
                assert(por_n && hold && !grant && !storage_fault && !escalated);
                if (!$past(storage_req)) assert(!$past(storage_ack));
                if (!$past(storage_ack) && $past(storage_req))
                    assert(storage_retire == $past(storage_retire));
            end
            if (storage_retire) assert(storage_req && rma && retire_allowed);
            if (por_n && storage_fault) assert(fatal && !grant && !cleanup_done);
            if (grant) begin
                assert(por_n && authorized && eligible && owner_valid);
                assert(!platform_fault && !entropy_fault && !escalated);
                assert(!hold && !rma);
            end
            if (cleanup_done) begin
                assert(acknowledged && !storage_req && !storage_ack && !storage_fault);
                assert(!rma || retire_allowed);
                assert($past(!storage_req && !storage_ack) && $past(rma) == rma);
                assert(hold && ram_clean && !grant && !escalated && &clean);
                assert($past(por_n && hold && ram_clean && &clean));
            end
            if (por_n && $past(fatal)) assert(fatal && !grant);
            if (por_n && $past(escalated)) assert(escalated);
            if (por_n && &missing) assert(escalated);
        end
    end
endmodule
`default_nettype wire
