// SPDX-License-Identifier: Apache-2.0
`default_nettype none
module se_enrollment (
    input wire clk, por_n, eligible, authorized, key_valid, fault, enroll_i,
    input wire [31:0] owner_i,
    input wire [255:0] device_i, signer_i
);
    wire enroll_ready, enrolled;
    wire [255:0] device_id, pinned_signer;
    quarc_se_enrollment dut (.*);
    wire trusted = por_n && eligible && authorized && key_valid && !fault && |owner_i;
    wire accept = enroll_ready && enroll_i && |device_i && |signer_i;
    logic past_valid = 0;
    always @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!por_n);
        else begin
            if (!trusted) assert(!enrolled && !enroll_ready);
            if (!enrolled) assert({device_id,pinned_signer} == 0);
            if (enroll_ready) assert(!enrolled && $past(trusted && !enroll_i && !enrolled));
            if (!trusted || owner_i != $past(owner_i)) assert(!enrolled);
            else begin
                assert(enrolled == $past(enrolled || accept));
                if ($past(accept))
                    assert({device_id,pinned_signer} == $past({device_i,signer_i}));
                if ($past(enrolled))
                    assert({device_id,pinned_signer} == $past({device_id,pinned_signer}));
            end
        end
    end
endmodule
`default_nettype wire
