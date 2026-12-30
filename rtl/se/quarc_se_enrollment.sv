// SPDX-License-Identifier: CERN-OHL-P-2.0
// Volatile binding from the trusted provisioning port only.
`timescale 1ns/1ps
`default_nettype none
module quarc_se_enrollment (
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
    wire trusted = por_n && eligible && authorized && key_valid && !fault && |owner_i;
    assign enrolled = trusted && owner != 0 && owner_i == owner;
    assign enroll_ready = trusted && armed && owner == 0;
    assign device_id = enrolled ? device : 0;
    assign pinned_signer = enrolled ? signer : 0;
    // A held request cannot cross boot, key generation or revocation.
    always_ff @(posedge clk) begin
        armed <= trusted && !enroll_i && owner == 0;
        if (!trusted || (owner != 0 && owner != owner_i)) begin
            owner <= 0;
            device <= 0;
            signer <= 0;
        end else if (enroll_ready && enroll_i && |device_i && |signer_i) begin
            owner <= owner_i;
            device <= device_i;
            signer <= signer_i;
        end
    end
endmodule
`default_nettype wire
