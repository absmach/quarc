// SPDX-License-Identifier: CERN-OHL-P-2.0
// Optional private ROM write aperture. The platform must supply trusted bus provenance,
// invalidate the window on abort and flush old writes before a new attempt.
`default_nettype none
`timescale 1ns/1ps
module quarc_rom_response #(
    parameter logic [31:0] Base = 32'h4000_0000
) (
    input wire clk_i, rst_ni, rom_enable_i, verify_ready_i,
    input wire write_i, trusted_master_i,
    input wire [31:0] addr_i, data_i,
    input wire [3:0] be_i,
    output wire verdict_valid_o, signature_ok_o, key_allowed_o,
    output wire [31:0] verdict_attempt_o, version_o,
    output wire [1:0] verdict_source_o,
    output wire [255:0] verdict_image_o
);
    logic [3:0] next_word;
    logic [31:0] attempt, version;
    logic [1:0] source;
    logic [255:0] digest;
    logic complete, approved;
    wire active = rst_ni && rom_enable_i && verify_ready_i;
    wire [31:0] expected = Base + {26'b0,next_word,2'b00};
    wire valid_write = trusted_master_i && be_i == 4'hf && addr_i == expected;
    assign verdict_valid_o = active && complete;
    // The ROM makes both checks and emits a single final decision.
    assign signature_ok_o = verdict_valid_o && approved;
    assign key_allowed_o = signature_ok_o;
    assign verdict_attempt_o = attempt;
    assign verdict_source_o = source;
    assign verdict_image_o = digest;
    assign version_o = signature_ok_o ? version : 0;

    always_ff @(posedge clk_i) begin
        if (!active) begin
            next_word <= 1;
            complete <= 0;
            approved <= 0;
            attempt <= 0;
            source <= 0;
            version <= 0;
            digest <= 0;
        end else if (write_i && !complete) begin
            if (valid_write && next_word != 0 && (next_word != 2 || data_i < 3)) begin
                next_word <= next_word == 11 ? 0 : next_word + 1'b1;
                case (next_word)
                    1: attempt <= data_i;
                    2: source <= data_i[1:0];
                    3: version <= data_i;
                    // Each little-endian store supplies four SHA-256 bytes.
                    default: digest <= {digest[223:0], data_i[7:0], data_i[15:8],
                                        data_i[23:16], data_i[31:24]};
                endcase
            end else begin
                complete <= 1;
                approved <= valid_write && next_word == 0 && data_i == 1 &&
                            attempt != 0 && version != 0;
            end
        end
    end
endmodule
`default_nettype wire
