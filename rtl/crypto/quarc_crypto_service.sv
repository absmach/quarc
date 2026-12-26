// SPDX-License-Identifier: CERN-OHL-P-2.0
// One private firmware client. Bus requests are already granted, with the
// read response due on the following cycle. No host address reaches the KUE.
`default_nettype none
`timescale 1ns/1ps
module quarc_crypto_service (
    input wire clk, rst_n, live,
    input wire [7:0] slot_mask,
    input wire psel, penable, pwrite,
    input wire [7:0] paddr,
    input wire [2:0] pprot,
    input wire [3:0] pstrb,
    input wire [31:0] pwdata,
    output wire pready, pslverr, irq,
    output wire [31:0] prdata,

    input wire req, we,
    input wire [7:0] addr,
    input wire [3:0] be,
    input wire [31:0] wdata,
    output logic ack, error,
    output logic [31:0] rdata,
    input wire kem_idle, kem_submit, kem_commit,
    output wire authorized, busy, pending
);
    wire offer, available, space, wipe;
    wire [6:0] command;
    wire [31:0] word_in;
    logic [6:0] claimed;
    logic active, submitted, committed, clean;
    wire bus = live && req && be == 15;
    wire poll = bus && !we && addr == 0;
    wire claim = poll && offer && kem_idle && !active;
    wire pop = bus && !we && addr == 4 && active && available;
    wire push = bus && we && addr == 8 && active && committed && space;
    wire report = bus && we && addr == 12 && active && kem_idle;
    wire success = report && wdata == 1 && committed;
    wire failure = report && wdata == 2;
    assign busy = offer || active;
    // Keep counting during dispatch, firmware execution and both cleanup
    // phases. Waiting for the host to upload or collect data is unbounded.
    assign pending = busy || wipe;
    assign authorized = live && active && !submitted && be == 15 &&
                        wdata == {25'b0,claimed} && slot_mask[claimed[6:4]];

    always_ff @(posedge clk) begin
        ack <= rst_n && req;
        error <= rst_n && req && !(poll || pop || push || success || failure);
        rdata <= claim ? {25'b0,command} : pop ? word_in : 0;
        // A new wipe must first sample low, including after revocation.
        clean <= live && wipe && kem_idle && !active;
        if (!live || wipe || success || failure) begin
            active <= 0;
            claimed <= 0;
            submitted <= 0;
            committed <= 0;
        end else begin
            if (claim) begin
                active <= 1;
                claimed <= command;
            end
            if (kem_submit && authorized) submitted <= 1;
            if (submitted && kem_commit) committed <= 1;
        end
    end

    quarc_crypto_mailbox transport (
        .clk_i(clk), .rst_ni(rst_n), .access_i(live), .abort_i(1'b0),
        .psel_i(psel), .penable_i(penable), .pwrite_i(pwrite), .paddr_i(paddr),
        .pprot_i(pprot), .pstrb_i(pstrb), .pwdata_i(pwdata), .pready_o(pready),
        .pslverr_o(pslverr), .irq_o(irq), .prdata_o(prdata),
        .cmd_valid_o(offer), .cmd_ready_i(claim), .cmd_o(command),
        .input_valid_o(available), .input_ready_i(pop), .input_data_o(word_in),
        .result_valid_i(push), .result_ready_o(space), .result_data_i(wdata),
        .complete_i(success), .failed_i(failure), .wipe_req_o(wipe), .wipe_done_i(clean)
    );
`ifdef FORMAL
    logic past_valid = 0;
    always @(posedge clk) begin
        past_valid <= 1;
        assume(!live || rst_n);
        if (!past_valid) assume(!rst_n);
        if (!live) assert(!authorized && !push && !success && !irq);
        if (past_valid) begin
            if (offer || active || wipe) assert(pending);
            if (submitted) assert(active && !authorized);
            if (committed) assert(submitted);
            if (authorized) begin
                assert(active && slot_mask[wdata[6:4]]);
                assert(wdata == {25'b0,claimed} && be == 15);
            end
            if (push || success) assert(committed);
            if (!$past(live)) assert(!active && !submitted && !committed && !clean);
            if (active && !$past(active)) assert($past(claim) && claimed == $past(command));
            if (active && $past(active)) assert(claimed == $past(claimed));
            if (submitted && !$past(submitted)) assert($past(kem_submit && authorized));
            if (committed && !$past(committed)) assert($past(submitted && kem_commit));
            if (clean) assert($past(wipe && kem_idle && !active && live));
            cover(kem_submit && authorized);
            cover(push);
        end
    end
`endif
endmodule
`default_nettype wire
