// SPDX-License-Identifier: CERN-OHL-P-2.0
// Volatile APB4 service. Only the trusted fabric drives authority, lifecycle
// and entropy. Session shares connect exclusively to a private consumer.
`default_nettype none
`timescale 1ns/1ps
module quarc_crypto #(
    parameter int CounterBits = 21
) (
    input wire clk_i, rst_ni, access_i, abort_i,
    input wire [1:0] lifecycle_i,
    input wire [7:0] slot_mask_i,
    input wire psel_i, penable_i, pwrite_i,
    input wire [7:0] paddr_i,
    input wire [2:0] pprot_i,
    input wire [3:0] pstrb_i,
    input wire [31:0] pwdata_i,
    output wire pready_o, pslverr_o, irq_o, timeout_o,
    output wire [31:0] prdata_o,
    input wire entropy_valid_i, entropy_fail_i,
    input wire [31:0] entropy_word_i,
    output wire idle_o, slot_valid_o,
    output wire entropy_ready_o, session_valid_o,
    output wire [255:0] session0_o, session1_o
);
    typedef enum logic [2:0] {Idle, Upload, Submit, Run, Read, Deliver, Complete, Fail} state_t;
    state_t state;
    logic [6:0] command;
    logic [8:0] remaining;
    logic [9:0] owner;
    logic running, clean, released;
    wire offer, available, space, wipe, idle, commit, ack, session, entropy_ready, slot_valid;
    wire [6:0] offered;
    wire [31:0] word_in, word_out;
    wire [255:0] share0, share1;
    wire grant = rst_ni && access_i && !abort_i && !entropy_fail_i &&
                 lifecycle_i != 3 && owner[7:0] == slot_mask_i;
    wire live = grant && !timeout_o && owner[9:8] == lifecycle_i;
    // A trusted forward transition between jobs clears public state and
    // session visibility but preserves provisioned slots for the same owner.
    wire advance = running && grant && !timeout_o && idle && state == Idle && !offer &&
                   ((owner[9:8] == 0 && lifecycle_i == 1 && slot_valid) ||
                    (owner[9:8] == 1 && lifecycle_i == 2));
    // Pulse private reset on revocation. Keep clocking the physical scrub
    // even if the previous owner never returns.
    wire kem_reset_n = rst_ni && !(running && !live && !advance);
    wire claim = live && state == Idle && idle && offer;
    wire send = live && state == Upload && available;
    wire submit = live && state == Submit;
    wire fetch = live && state == Read;
    wire deliver = live && state == Deliver && ack;
    wire generate_key = command[3:0] == 2;
    wire encaps = command[3:0] == 5;
    wire permitted = slot_mask_i[command[6:4]] &&
                     (generate_key ? lifecycle_i < 2 : lifecycle_i != 0);
    wire success = live && state == Complete;
    wire failure = live && state == Fail;

    quarc_crypto_watchdog #(.CounterBits(CounterBits)) watchdog (
        .clk_i, .grant_i(grant), .pending_i(wipe || offer || state != Idle),
        .timeout_o, .restart_o()
    );
    quarc_crypto_mailbox mailbox_i (
        .clk_i, .rst_ni, .access_i(live), .abort_i,
        .psel_i, .penable_i, .pwrite_i, .paddr_i, .pprot_i, .pstrb_i, .pwdata_i,
        .pready_o, .pslverr_o, .irq_o, .prdata_o,
        .cmd_valid_o(offer), .cmd_ready_i(claim), .cmd_o(offered),
        .input_valid_o(available), .input_ready_i(send), .input_data_o(word_in),
        .result_valid_i(deliver), .result_ready_o(space), .result_data_i(word_out),
        .complete_i(success), .failed_i(failure), .wipe_req_o(wipe), .wipe_done_i(clean)
    );
    // No host address or write enable reaches the private command aperture.
    kem_private kem (
        .clk(clk_i), .rst_n(kem_reset_n), .command_allowed(submit && permitted),
        .idle, .slot_valid, .commit,
        .bus_req(claim || send || submit || fetch), .bus_we(!fetch), .bus_be(4'hf),
        .bus_addr(claim ? 8'h28 : send ? (encaps ? 8'h30 : 8'h20) :
                  fetch ? (generate_key ? 8'h24 : 8'h34) : 8'h00),
        .bus_wdata(send ? word_in : submit ? {25'b0,command} : 0),
        .bus_rdata(word_out), .bus_ack(ack), .irq_done(), .irq_error(),
        .entropy_valid(live && entropy_valid_i), .entropy_fail(entropy_fail_i),
        .entropy_word(entropy_word_i), .entropy_ready,
        .session_valid(session), .session0(share0), .session1(share1)
    );
    // Private lifecycle handshakes. Engine idle includes the RAM sweep.
    assign idle_o = idle && state == Idle && !offer;
    assign slot_valid_o = live && slot_valid;
    assign entropy_ready_o = live && entropy_ready;
    assign session_valid_o = live && released && session && !offer;
    assign session0_o = session_valid_o ? share0 : 0;
    assign session1_o = session_valid_o ? share1 : 0;

    always_ff @(posedge clk_i) begin
        owner <= {lifecycle_i,slot_mask_i};
        running <= live || advance;
        clean <= live && wipe && idle && state == Idle;
        if (!live) begin
            state <= Idle;
            command <= 0;
            remaining <= 0;
            released <= 0;
        end else case (state)
            Idle: if (claim) begin
                released <= 0;
                command <= offered;
                remaining <= offered[3:0] == 2 ? 296 : 272;
                state <= Upload;
            end
            Upload: if (!available) state <= Submit;
            Submit: state <= Run;
            Run: if (commit) state <= (generate_key || encaps) ? Read : Complete;
                 else if (idle) state <= Fail;
            Read: state <= Deliver;
            Deliver: if (!ack || !space) state <= Fail;
                     else begin
                         remaining <= remaining - 1'b1;
                         state <= remaining == 1 ? Complete : Read;
                     end
            Complete: begin
                released <= !generate_key;
                state <= Idle;
            end
            default: state <= Idle;
        endcase
    end
endmodule
`default_nettype wire
