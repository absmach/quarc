// SPDX-License-Identifier: CERN-OHL-P-2.0
`timescale 1ns/1ps
`default_nettype none
module quarc_rot_nor_storage #(
    parameter integer AddrBits = 12,
    parameter logic [23:0] Base = 24'h100000,
    parameter integer TimeoutBits = 28,
    parameter integer SpiTimeoutBits = 25
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire grant_i, repair_i,
    input wire req_i, write_i,
    input wire [31:0] addr_i, wdata_i,
    output wire idle_o, done_o, error_o,
    output wire [31:0] rdata_o,
    output wire cs_no, sck_o, mosi_o,
    input wire miso_i
);
    wire launch, erase, prog, sel, bank, ready, complete, error;
    wire [31:0] offset, payload, response;
    wire go, wipe, store, spi_idle, spi_done, spi_error;
    wire [23:0] physical;
    wire [31:0] word_out, word_in;
    logic writing, repairing;
    // Do not continue a multi-command job after revocation or a port fault.
    wire stop = abort_i || error_o || (writing && (!grant_i || (repairing && !repair_i)));
    always_ff @(posedge clk_i) begin
        if (!cold_ni || !rst_ni || stop || complete) begin
            writing <= 0;
            repairing <= 0;
        end else if (launch) begin
            writing <= erase || prog;
            repairing <= repair_i;
        end
    end
    quarc_rot_flash #(.AddrBits(AddrBits), .TimeoutBits(TimeoutBits)) adapter (
        .clk_i(clk_i), .cold_ni(cold_ni), .rst_ni(rst_ni), .abort_i(abort_i),
        .grant_i(grant_i), .repair_i(repair_i), .req_i(req_i), .write_i(write_i),
        .addr_i(addr_i), .wdata_i(wdata_i), .idle_o(idle_o), .done_o(done_o), .error_o(error_o),
        .rdata_o(rdata_o), .launch_o(launch), .erase_o(erase), .program_o(prog),
        .selector_o(sel), .bank_o(bank), .offset_o(offset), .data_o(payload),
        .idle_i(ready), .done_i(complete), .error_i(error || (stop && !abort_i)), .data_i(response)
    );
    quarc_rot_nor #(.AddrBits(AddrBits), .Base(Base)) backend (
        .clk_i(clk_i), .cold_ni(cold_ni), .rst_ni(rst_ni), .abort_i(stop),
        .launch_i(launch), .erase_i(erase), .program_i(prog), .selector_i(sel),
        .bank_i(bank), .offset_i(offset), .data_i(payload), .idle_o(ready),
        .done_o(complete), .error_o(error), .data_o(response),
        .start_o(go), .erase_o(wipe), .program_o(store), .address_o(physical),
        .payload_o(word_out), .idle_i(spi_idle), .done_i(spi_done),
        .error_i(spi_error), .response_i(word_in)
    );
    quarc_rot_spi_nor #(.TimeoutBits(SpiTimeoutBits)) phy (
        .clk_i(clk_i), .cold_ni(cold_ni), .rst_ni(rst_ni), .abort_i(stop),
        .start_i(go), .erase_i(wipe), .program_i(store), .address_i(physical),
        .payload_i(word_out), .idle_o(spi_idle), .done_o(spi_done),
        .error_o(spi_error), .response_o(word_in),
        .cs_no(cs_no), .sck_o(sck_o), .mosi_o(mosi_o), .miso_i(miso_i)
    );
`ifdef FORMAL
    // Record each accepted job from the pins, independently of writing and repairing.
    logic past_valid = 0;
    logic busy, job_write, job_repair;
    wire down = !cold_ni || !rst_ni || abort_i;
    wire revoked = busy && job_write && (!grant_i || (job_repair && !repair_i));
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        if (down || error_o || done_o) busy <= 0;
        else if (launch) busy <= 1;
        if (launch) {job_write,job_repair} <= {write_i,repair_i};
        if (past_valid) begin
            // The device sees no clock or select once authority is gone.
            if (down || error_o || revoked) assert(cs_no && !sck_o && !mosi_o && !go);
            if (down) assert(!(idle_o || done_o || error_o));
            if (wipe || store) assert(go && busy && job_write && grant_i);
            if (!cs_no) assert(busy);
            if (!down && $past(!down && revoked)) assert(error_o);
            if (!down && $past(!down && error_o)) assert(error_o);
            cover(go && busy && !job_write);
        end
    end
`endif
endmodule
`default_nettype wire
