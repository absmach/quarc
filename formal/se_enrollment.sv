// SPDX-License-Identifier: Apache-2.0
`default_nettype none
module se_enrollment (
    input wire clk, por_n, eligible, authorized, key_valid, fault, enroll_i,
    input wire [31:0] owner_i, record_owner_i,
    input wire [255:0] device_i, signer_i, public_id, record_device_i, record_signer_i,
    input wire record_valid_i
);
    logic past_valid = 0;
    always @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!por_n);
    end
    for (genvar stored=0; stored<2; stored++) begin : profile
        wire enroll_ready, enrolled;
        wire [255:0] device_id, pinned_signer;
        quarc_se_enrollment #(.HasStorage(stored != 0)) dut (.*);
        wire trusted = por_n && eligible && authorized && key_valid && !fault &&
                       |owner_i && |public_id && (!stored || (record_valid_i &&
                       owner_i == record_owner_i && public_id == record_device_i && |record_signer_i));
        wire accept = enroll_ready && enroll_i && device_i == public_id && |signer_i &&
                      (!stored || signer_i == record_signer_i);
        always @(posedge clk) if (past_valid) begin
            if (!trusted) assert(!enrolled && !enroll_ready);
            if (!enrolled) assert({device_id,pinned_signer} == 0);
            else begin
                assert(device_id == public_id && |pinned_signer);
                if (stored) assert(record_valid_i && record_owner_i == owner_i &&
                    record_signer_i == pinned_signer && record_device_i == device_id);
            end
            if (enroll_ready) assert(!enrolled && $past(trusted && !enroll_i && !enrolled));
            if (!trusted || owner_i != $past(owner_i) || public_id != $past(public_id) ||
                (stored && record_signer_i != $past(record_signer_i))) assert(!enrolled);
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
