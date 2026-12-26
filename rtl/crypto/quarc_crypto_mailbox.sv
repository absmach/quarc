// SPDX-License-Identifier: CERN-OHL-P-2.0
// Public ML-KEM transport. Only the trusted service may drive responses.
// The host has no addressing path to private registers or key storage.
`default_nettype none
`timescale 1ns/1ps
module quarc_crypto_mailbox (
    input wire clk_i, rst_ni, access_i, abort_i,
    input wire psel_i, penable_i, pwrite_i,
    input wire [7:0] paddr_i,
    input wire [2:0] pprot_i,
    input wire [3:0] pstrb_i,
    input wire [31:0] pwdata_i,
    output wire pready_o, pslverr_o, irq_o,
    output logic [31:0] prdata_o,

    // The service consumes the complete input before producing output.
    output wire cmd_valid_o,
    input wire cmd_ready_i,
    output wire [6:0] cmd_o,
    output wire input_valid_o,
    input wire input_ready_i,
    output wire [31:0] input_data_o,
    input wire result_valid_i,
    output wire result_ready_o,
    input wire [31:0] result_data_i,
    input wire complete_i, failed_i,
    output wire wipe_req_o,
    input wire wipe_done_i
);
    localparam logic [8:0] PkWords = 296, CtWords = 272;
    localparam logic [7:0] Command = 0, Status = 4, IrqEnable = 8,
                           Clear = 12, Upload = 16, Download = 20;
    typedef enum logic [2:0] {Drain, Clean, Idle, Dispatch, Send, Receive, Report} phase_t;
    phase_t phase;
    logic [31:0] buffer [0:295];
    logic [31:0] read_data;
    logic [8:0] uploaded, sent, received, consumed, expected;
    logic [6:0] command;
    logic failed, report_pending, irq_enable;
    wire live = rst_ni && access_i && !abort_i;
    wire report = live && phase == Report;
    wire readable = report && !failed && consumed < received;
    wire idle = live && phase == Idle;
    wire transfer = psel_i && penable_i;
    wire setup = psel_i && !penable_i;
    wire [3:0] op = pwdata_i[3:0];
    wire [2:0] slot = pwdata_i[6:4];
    wire legal_cmd = pwdata_i[31:7] == 0 &&
                     ((op == 1 && slot != 0 && uploaded == CtWords) ||
                      (op == 2 && slot != 0 && uploaded == 0) ||
                      (op == 5 && slot == 0 && uploaded == PkWords));
    // Bind one access to its setup phase, including synchronous read data.
    logic armed;
    logic [7:0] addr;
    logic [31:0] wdata;
    logic [3:0] strb;
    logic write_access;
    wire matching = armed && addr == paddr_i && write_access == pwrite_i &&
                    strb == pstrb_i && (!pwrite_i || wdata == pwdata_i);
    wire bus_ok = live && matching && pprot_i == 3'b001 &&
                  (pwrite_i ? pstrb_i == 15 : pstrb_i == 0);
    logic legal;
    always @* begin
        legal = 0;
        case (paddr_i)
            Command: legal = pwrite_i && idle && legal_cmd;
            Status: legal = !pwrite_i;
            IrqEnable: legal = !pwrite_i || pwdata_i[31:1] == 0;
            Clear: legal = pwrite_i && (idle || report) && pwdata_i == 1;
            Upload: legal = pwrite_i && idle && uploaded < PkWords;
            Download: legal = !pwrite_i && readable;
            default: legal = 0;
        endcase
    end
    assign pready_o = rst_ni;
    assign pslverr_o = transfer && pready_o && !(bus_ok && legal);
    wire accept = transfer && pready_o && bus_ok && legal;
    assign irq_o = report && irq_enable;
    assign wipe_req_o = !live || phase == Drain || phase == Clean;
    assign cmd_valid_o = live && phase == Dispatch;
    assign cmd_o = cmd_valid_o ? command : 0;
    assign input_valid_o = live && phase == Send && !failed_i && !complete_i;
    assign input_data_o = input_valid_o ? read_data : 0;
    assign result_ready_o = live && phase == Receive && received < expected &&
                            !failed_i && !complete_i;

    always_comb begin
        prdata_o = 0;
        if (accept && !pwrite_i) case (paddr_i)
            Status: prdata_o = {7'b0, readable ? received-consumed : 9'b0,
                                3'b0, uploaded, readable, report && failed, report, idle};
            IrqEnable: prdata_o = {31'b0,irq_enable};
            Download: prdata_o = read_data;
            default: prdata_o = 0;
        endcase
    end

    // One synchronous public buffer. No simultaneous reads and writes.
    wire upload_word = accept && paddr_i == Upload;
    wire result_word = result_valid_i && result_ready_o;
    wire fetch_first = cmd_valid_o && cmd_ready_i && uploaded != 0;
    wire fetch_next = input_valid_o && input_ready_i && sent + 1'b1 < uploaded;
    wire fetch_result = setup && !pwrite_i && paddr_i == Download && readable;
    wire [8:0] read_addr = fetch_result ? consumed : fetch_first ? 0 : sent + 1'b1;
    wire [8:0] write_addr = upload_word ? uploaded : received;
    always_ff @(posedge clk_i) begin
        if (upload_word || result_word)
            buffer[write_addr] <= upload_word ? pwdata_i : result_data_i;
        if (fetch_first || fetch_next || fetch_result)
            read_data <= buffer[read_addr];
    end

    always_ff @(posedge clk_i) begin
        armed <= live && setup && legal && pprot_i == 3'b001;
        if (setup) begin
            addr <= paddr_i;
            wdata <= pwdata_i;
            strb <= pstrb_i;
            write_access <= pwrite_i;
        end
        if (!live) begin
            phase <= Drain;
            report_pending <= 0;
            failed <= 0;
            irq_enable <= 0;
            command <= 0;
            uploaded <= 0;
            received <= 0;
            expected <= 0;
            sent <= 0;
            consumed <= 0;
        end else begin
            if (accept && pwrite_i && paddr_i == IrqEnable) irq_enable <= pwdata_i[0];
            if (accept && paddr_i == Clear) begin
                uploaded <= 0;
                received <= 0;
                consumed <= 0;
                failed <= 0;
                report_pending <= 0;
                phase <= Idle;
            end else case (phase)
                // A stale high acknowledgement cannot release a new job.
                Drain: if (!wipe_done_i) phase <= Clean;
                Clean: if (wipe_done_i) begin
                    if (report_pending) phase <= Report;
                    else phase <= Idle;
                end
                Idle: if (accept && paddr_i == Upload) uploaded <= uploaded + 1'b1;
                      else if (accept && paddr_i == Command) begin
                          command <= pwdata_i[6:0];
                          expected <= op == 2 ? PkWords : op == 5 ? CtWords : 0;
                          sent <= 0;
                          phase <= Dispatch;
                      end
                Dispatch: if (failed_i || complete_i || result_valid_i) begin
                    failed <= 1;
                    report_pending <= 1;
                    uploaded <= 0;
                    phase <= Drain;
                end else if (cmd_ready_i) begin
                    if (uploaded == 0) phase <= Receive;
                    else phase <= Send;
                end
                Send, Receive: begin
                    if (failed_i || complete_i || (result_valid_i && !result_ready_o)) begin
                        failed <= failed_i || !complete_i || result_valid_i ||
                                  phase != Receive || received != expected;
                        report_pending <= 1;
                        uploaded <= 0;
                        phase <= Drain;
                    end else if (phase == Send && input_ready_i) begin
                        sent <= sent + 1'b1;
                        if (sent + 1'b1 == uploaded) phase <= Receive;
                    end else if (result_valid_i && result_ready_o)
                        received <= received + 1'b1;
                end
                Report: if (accept && paddr_i == Download) consumed <= consumed + 1'b1;
                default: begin
                    phase <= Drain;
                    report_pending <= 0;
                end
            endcase
        end
    end
`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!rst_ni);
        if (!live) begin
            assert(wipe_req_o && !irq_o && !accept && !cmd_valid_o);
            assert(!input_valid_o && !result_ready_o && prdata_o == 0);
        end
        if (!accept || pwrite_i) assert(prdata_o == 0);
        if (!input_valid_o) assert(input_data_o == 0);
        if (past_valid && (upload_word || result_word)) begin
            assert(write_addr < PkWords);
            assert(!(fetch_first || fetch_next || fetch_result));
        end
        if (past_valid && (fetch_first || fetch_next || fetch_result))
            assert(read_addr < PkWords);
        if (past_valid) begin
            assert(phase <= Report);
            if ((phase == Drain || phase == Clean) && !report_pending) assert(received == 0);
            if (phase == Dispatch) assert(sent == 0);
            assert(uploaded <= PkWords && consumed <= received && received <= expected);
            assert(expected == 0 || expected == CtWords || expected == PkWords);
            if (phase == Idle || phase == Dispatch || phase == Send)
                assert(received == 0);
            if (phase == Send) assert(sent < uploaded);
            if (phase == Report && !failed) assert(received == expected);
            if (phase == Report) assert(report_pending);
            if (phase == Clean || phase == Drain) begin
                if (report_pending && !failed) assert(received == expected);
            end
            if (accept) begin
                assert($past(live && setup && legal && pprot_i == 1));
                assert(pprot_i == 1 && (pwrite_i ? pstrb_i == 15 : pstrb_i == 0));
                assert({paddr_i,pwrite_i,pstrb_i} == $past({paddr_i,pwrite_i,pstrb_i}));
                if (pwrite_i) assert(pwdata_i == $past(pwdata_i));
                if (paddr_i == Download)
                    assert(report && !failed && consumed < received && $past(readable));
            end
            if (phase == Dispatch && $past(phase) != Dispatch)
                assert($past(accept && paddr_i == Command && legal_cmd));
            if (phase == Report && $past(phase) != Report)
                assert($past(live && phase == Clean && wipe_done_i && report_pending));
            if (phase == Clean && $past(phase) != Clean)
                assert($past(live && phase == Drain && !wipe_done_i));
            if (!$past(live)) assert(phase == Drain && !report_pending && !irq_enable);
            if ($past(cmd_valid_o && !cmd_ready_i && !failed_i && !complete_i && !result_valid_i) && live)
                assert(cmd_valid_o && cmd_o == $past(cmd_o));
            cover(cmd_valid_o && cmd_ready_i);
            cover(irq_o && failed);
            cover(pslverr_o && pwrite_i && pstrb_i != 15);
        end
    end
`endif
endmodule
`default_nettype wire
