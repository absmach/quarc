// SPDX-License-Identifier: Apache-2.0
// The RoT policy storage path from the policy store to the F-RAM pins, wired
// as in quarc_rot_v1 and quarc_rot_managed, for tb/random/test_policy_chain.py.
`timescale 1ns/1ps
`default_nettype none
module policy_chain (
    input wire clk, por_n, cold_n, rst_n, abort, access,
    input wire advance, confirm,
    input wire [1:0] target,
    input wire [31:0] version,
    output wire ready, done, denied, failed,
    output wire [1:0] state,
    output wire [31:0] floor,
    output wire cs_n, sck, mosi,
    input wire miso
);
    wire valid, error, ack, store_fault, selector_we;
    wire [67:0] bank0, bank1, bank_data;
    wire [1:0] selector, bank_we, selector_data;
    wire req, write, idle, reply, media_error;
    wire [2:0] addr, index;
    wire [31:0] wdata, rdata;
    wire start, program_word, quiet, complete, fram_fault;
    wire [41:0] code, sensed;
    assign failed = error || store_fault;

    policy_store store (
        .clk, .rst_n(cold_n && rst_n && !abort && valid && !error), .advance, .confirm, .target,
        .verified_version(version), .ready, .fault(store_fault), .done, .denied, .state,
        .version_floor(floor), .program_ack(ack), .bank0, .bank1, .selector, .bank_we,
        .selector_data, .selector_we, .bank_data
    );
    quarc_policy_nvm #(.TimeoutBits(10)) adapter (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(rst_n), .abort_i(abort), .storage_valid_o(valid),
        .storage_error_o(error), .program_ack_o(ack), .bank0_o(bank0), .bank1_o(bank1),
        .selector_o(selector), .bank_we_i(bank_we), .selector_data_i(selector_data),
        .selector_we_i(selector_we), .bank_data_i(bank_data), .req_o(req), .write_o(write),
        .addr_o(addr), .wdata_o(wdata), .idle_i(idle), .done_i(reply), .error_i(media_error),
        .rdata_i(rdata)
    );
    quarc_policy_media media (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(rst_n), .abort_i(abort), .req_i(req), .write_i(write),
        .addr_i(addr), .wdata_i(wdata), .idle_o(idle), .done_o(reply), .error_o(media_error),
        .rdata_o(rdata), .access_i(access), .program_i(access), .start_o(start),
        .program_o(program_word), .index_o(index), .code_o(code), .quiet_i(quiet),
        .complete_i(complete), .fault_i(fram_fault), .code_i(sensed)
    );
    quarc_policy_fram fram (
        .clk_i(clk), .por_ni(por_n), .start_i(start), .program_i(program_word), .index_i(index),
        .code_i(code), .quiet_o(quiet), .complete_o(complete), .fault_o(fram_fault),
        .code_o(sensed), .cs_no(cs_n), .sck_o(sck), .mosi_o(mosi), .miso_i(miso)
    );
endmodule
`default_nettype wire
