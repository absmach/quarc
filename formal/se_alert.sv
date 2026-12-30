// SPDX-License-Identifier: Apache-2.0
`default_nettype none
module se_alert (
    input wire clk, por_n, authorized, eligible, owner_valid,
    input wire platform_fault, entropy_fault, signer_fault,
    input wire ram_clean, rma,
    input wire [4:0] clean
);
    wire hold, grant, cleanup_done, fatal, escalated;
    quarc_se_alert #(.TimeoutBits(3)) dut (.*);
    logic past_valid=0;
    logic [8:0] missing;
    always @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!por_n);
        if (!por_n) missing <= 0;
        else missing <= {missing[7:0],hold && !(ram_clean && &clean)};
        if (past_valid) begin
            if (por_n && !hold && $past(hold)) assert($past(cleanup_done && !fatal && !rma));
            if (grant) begin
                assert(por_n && authorized && eligible && owner_valid);
                assert(!platform_fault && !entropy_fault && !escalated);
                assert(!hold && !rma);
            end
            if (cleanup_done) begin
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
