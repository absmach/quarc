// SPDX-License-Identifier: Apache-2.0
`default_nettype none
module se_alert (
    input wire clk, por_n, authorized, eligible, owner_valid,
    input wire platform_fault, entropy_fault, signer_fault,
    input wire [4:0] clean
);
    wire grant, cleanup_done, fatal, escalated;
    quarc_se_alert #(.TimeoutBits(3)) dut (.*);
    logic past_valid=0;
    logic [8:0] missing;
    always @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!por_n);
        if (!por_n) missing <= 0;
        else missing <= {missing[7:0],!grant && !(&clean)};
        if (past_valid) begin
            if (grant) begin
                assert(por_n && authorized && eligible && owner_valid);
                assert(!platform_fault && !entropy_fault && !escalated);
                if (!$past(grant)) assert($past(cleanup_done && !fatal));
            end
            if (cleanup_done) begin
                assert(!grant && !escalated && &clean);
                assert($past(por_n && !grant && &clean));
            end
            if (por_n && $past(fatal)) assert(fatal && !grant);
            if (por_n && $past(escalated)) assert(escalated);
            if (por_n && &missing) assert(escalated);
        end
    end
endmodule
`default_nettype wire
