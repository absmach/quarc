// SPDX-License-Identifier: CERN-OHL-P-2.0
// Bind a supervisor request to the actual signing key and optional sealed record.
`timescale 1ns/1ps
`default_nettype none
module quarc_se_enrollment #(
    parameter bit HasStorage = 0
) (
    input wire [255:0] public_id,
    input wire record_valid_i,
    input wire [31:0] record_owner_i,
    input wire [255:0] record_device_i, record_signer_i,
    input wire clk, por_n, eligible, authorized, key_valid, fault,
    input wire [31:0] owner_i,
    input wire enroll_i,
    input wire [255:0] device_i, signer_i,
    output wire enroll_ready, enrolled,
    output wire [255:0] device_id, pinned_signer
);
    logic [31:0] owner;
    logic [255:0] device, signer;
    logic armed;
    // The protected backend asserts valid only after authenticating the
    // complete record and checking its current epoch and retirement state.
    wire record_ok = !HasStorage || (record_valid_i && record_owner_i == owner_i &&
                     record_device_i == public_id && |record_signer_i);
    wire trusted = por_n && eligible && authorized && key_valid && !fault &&
                   |owner_i && |public_id && record_ok;
    wire binding_ok = owner_i == owner && public_id == device &&
                   (!HasStorage || record_signer_i == signer);
    assign enrolled = trusted && owner != 0 && binding_ok;
    assign enroll_ready = trusted && armed && owner == 0;
    assign device_id = enrolled ? device : 0;
    assign pinned_signer = enrolled ? signer : 0;
    // A held request cannot cross boot, key generation or revocation.
    always_ff @(posedge clk) begin
        armed <= trusted && !enroll_i && owner == 0;
        if (!trusted || (owner != 0 && !binding_ok)) begin
            owner <= 0;
            device <= 0;
            signer <= 0;
        end else if (enroll_ready && enroll_i && device_i == public_id && |signer_i &&
                     (!HasStorage || signer_i == record_signer_i)) begin
            owner <= owner_i;
            device <= device_i;
            signer <= signer_i;
        end
    end
endmodule
`default_nettype wire
