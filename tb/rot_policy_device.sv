// SPDX-License-Identifier: Apache-2.0
// Locked floor 3 in slot zero. Keep both memory models across client resets.
`timescale 1ns/1ps
`default_nettype none
module rot_policy_device (
    input wire clk, cold, flush, req, wr,
    input wire [2:0] addr,
    input wire [31:0] wd,
    output wire idle, done, error,
    output wire [31:0] rd
);
    wire por = cold;
    wire cs_n,sck,mosi;
    logic miso=0;
`include "tb/policy_fram_device.svh"
    wire launch, write_slot, quiet, complete, fault, full;
    wire [1:0] slot;
    wire [63:0] payload, result;
    quarc_policy_counter #(.SlotBits(2)) counter (
        .clk_i(clk),.cold_ni(cold),.rst_ni(1'b1),.abort_i(flush),.por_ni(por),
        .access_i(1'b1),.program_i(1'b1),.req_i(req),.write_i(wr),
        .addr_i(addr),.wdata_i(wd),.idle_o(idle),.done_o(done),
        .error_o(error),.rdata_o(rd),.full_o(full),
        .otp_start_o(launch),.otp_program_o(write_slot),.otp_slot_o(slot),
        .otp_data_o(payload),.otp_data_i(result),.otp_quiet_i(quiet),
        .otp_done_i(complete),.otp_error_i(fault),
        .cs_no(cs_n),.sck_o(sck),.mosi_o(mosi),.miso_i(miso)
    );
    wire command, burn;
    wire [1:0] index;
    wire [63:0] record;
    logic [63:0] otp[0:3], sensed;
    logic reply=0;
    quarc_policy_otp #(.SlotBits(2)) adapter (
        .clk_i(clk),.por_ni(por),.client_live_i(cold && !flush),
        .access_i(1'b1),.program_i(1'b1),
        .start_i(launch),.write_i(write_slot),.slot_i(slot),.data_i(payload),
        .quiet_o(quiet),.done_o(complete),.error_o(fault),.data_o(result),
        .macro_start_o(command),.macro_write_o(burn),.macro_slot_o(index),
        .macro_data_o(record),.macro_quiet_i(!reply),.macro_done_i(reply),
        .macro_error_i(1'b0),.macro_data_i(sensed)
    );

    task automatic factory_media;
        for (int i=0;i<49;i++) mem[i]='1;
        // Address-tagged, inverted Hamming records for Locked, version 3.
        {mem[0],mem[1],mem[2],mem[3],mem[4],mem[5]}=48'hfe3800000003;
        {mem[8],mem[9],mem[10],mem[11],mem[12],mem[13]}=48'hfde1fffffff2;
        {mem[16],mem[17],mem[18],mem[19],mem[20],mem[21]}=48'hff4a00000007;
    endtask
    initial begin
        factory_media();
        otp[0]={~32'd3,32'd3};
        for (int i=1;i<4;i++) otp[i]=0;
    end
    always @(posedge clk) begin
        reply <= command;
        if (command) sensed <= otp[index];
        if (burn) begin
            if (index!=1 || otp[index]!==0 || record!=={~32'd5,32'd5})
                $fatal(1,"unexpected floor append");
            otp[index] <= record;
        end
    end
endmodule
`default_nettype wire
