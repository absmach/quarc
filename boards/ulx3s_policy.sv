// SPDX-License-Identifier: Apache-2.0
// Lab fixture. Only the external F-RAM survives FPGA reconfiguration.
`timescale 1ns/1ps
`default_nettype none
module ulx3s_policy (
    input wire clk_i, rst_ni,
    output wire storage_valid_o, storage_error_o, program_ack_o,
    output wire [67:0] bank0_o, bank1_o,
    output wire [1:0] selector_o,
    input wire [1:0] bank_we_i, selector_data_i,
    input wire selector_we_i,
    input wire [67:0] bank_data_i,
    output wire cs_no, sck_o, mosi_o,
    input wire miso_i
);
    // Allow >250 us at 25 MHz after configuration with stable supplies.
    logic [13:0] startup = 0;
    always_ff @(posedge clk_i) if (!startup[13]) startup <= startup + 1'b1;
    wire ready = startup[13];
    wire req, wr, idle, done, error;
    wire [2:0] addr;
    wire [31:0] wd, rd;
    quarc_policy_nvm adapter (
        .cold_ni(ready),.abort_i(1'b0),
        .req_o(req),.write_o(wr),.addr_o(addr),.wdata_o(wd),
        .idle_i(idle),.done_i(done),.error_i(error),.rdata_i(rd),.*
    );

    // Emulate blank-only OTP slots. No host interface or warm reset.
    logic [63:0] slots[0:3];
    initial begin
        slots[0] = {~32'd1,32'd1};
        for (integer i=1;i<4;i=i+1) slots[i] = 0;
    end
    wire launch, burn;
    wire [1:0] slot;
    wire [63:0] payload;
    logic [63:0] sensed;
    logic reply=0, failed=0;
    always_ff @(posedge clk_i) begin
        reply <= launch;
        if (launch) begin
            sensed <= slots[slot];
            if (burn) begin
                if (slot == 0 || slots[slot] != 0) failed <= 1;
                else slots[slot] <= payload;
            end
        end
    end
    quarc_policy_counter #(.SlotBits(2)) counter (
        .cold_ni(ready),.por_ni(ready),.abort_i(1'b0),
        .access_i(ready),.program_i(ready),.req_i(req),.write_i(wr),
        .addr_i(addr),.wdata_i(wd),.idle_o(idle),.done_o(done),
        .error_o(error),.rdata_o(rd),.full_o(),
        .otp_start_o(launch),.otp_program_o(burn),.otp_slot_o(slot),
        .otp_data_o(payload),.otp_data_i(sensed),.otp_quiet_i(!reply),
        .otp_done_i(reply),.otp_error_i(failed),.*
    );
endmodule
`default_nettype wire
