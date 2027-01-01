// SPDX-License-Identifier: CERN-OHL-P-2.0
// Factory-only writer for the first policy. Never infer eligibility from
// erased words. A trusted supervisor owns the job and the physical port.
`default_nettype none
`timescale 1ns/1ps
module quarc_policy_init #(
    parameter logic [31:0] MinimumVersion = 1,
    parameter integer TimeoutBits = 20
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire factory_grant_i, eligible_i, isolated_i, start_i,
    input wire [31:0] floor_i,
    output wire ready_o, done_o, fault_o,
    output wire req_o, write_o,
    output wire [2:0] addr_o,
    output wire [31:0] wdata_o,
    input wire idle_i, complete_i, error_i,
    input wire [31:0] rdata_i
);
    typedef enum logic [3:0] {Drain, Idle, Scan, Program, Verify, Publish,
                              CheckSelect, Done, Closed, Fault} phase_t;
    phase_t phase;
    logic [31:0] floor_q;
    logic [2:0] index;
    logic [1:0] prefix;
    logic [TimeoutBits-1:0] elapsed;
    wire live = cold_ni && rst_ni && !abort_i;
    wire authorized = live && factory_grant_i && eligible_i && isolated_i;
    // An all-ones first word is indistinguishable from erased media.
    wire legal = floor_i >= MinimumVersion && floor_i != 0 && !(&floor_i);
    wire job = authorized && legal && floor_q == floor_i && !start_i;
    wire transfer = phase == Scan || phase == Program || phase == Verify ||
                    phase == Publish || phase == CheckSelect;
    wire timeout = &elapsed && (phase == Drain || transfer);
    wire stray = complete_i && !transfer && phase != Drain;
    wire [33:0] policy = {2'b00,floor_q};
    wire [67:0] record = {~policy,policy};
    wire [31:0] expected = index == 0 ? record[31:0] :
                           index == 1 ? record[63:32] : {28'b0,record[67:64]};
    wire erased = &rdata_i;
    assign fault_o = live && (phase == Fault || error_i || timeout || stray);
    assign ready_o = phase == Idle && authorized && legal && !fault_o && idle_i;
    assign done_o = phase == Done && job && !fault_o;
    assign req_o = transfer && job && !fault_o;
    assign write_o = req_o && (phase == Program || phase == Publish);
    assign addr_o = phase == Publish || phase == CheckSelect ? 3'd6 : index;
    assign wdata_o = !write_o ? 0 : phase == Publish ? 32'd2 : expected;

    always_ff @(posedge clk_i) begin
        if (!live) begin
            phase <= Drain;
            elapsed <= 0;
            index <= 0;
            prefix <= 0;
            floor_q <= 0;
        end else begin
            if (phase == Drain && (!idle_i || complete_i)) elapsed <= elapsed + 1'b1;
            else if (transfer && !complete_i) elapsed <= elapsed + 1'b1;
            else elapsed <= 0;
            if (fault_o || (start_i && !ready_o) || ((transfer || phase == Done) && !job))
                phase <= Fault;
            else case (phase)
                Drain: if (idle_i && !complete_i) phase <= Idle;
                Idle: if (start_i) begin
                    floor_q <= floor_i;
                    phase <= Scan;
                end
                // Inspect every word before the first pulse. Bank 1 and
                // the selector must be erased, even when resuming.
                Scan: if (complete_i) begin
                    if (!erased && (index >= 3 || index != {1'b0,prefix} ||
                                    rdata_i != expected)) phase <= Fault;
                    else if (index == 6) begin
                        if (prefix == 3) begin
                            index <= 0;
                            phase <= Verify;
                        end else begin
                            index <= {1'b0,prefix};
                            phase <= Program;
                        end
                    end else begin
                        if (!erased) prefix <= prefix + 1'b1;
                        index <= index + 1'b1;
                    end
                end
                Program: if (complete_i) begin
                    if (index == 2) begin
                        index <= 0;
                        phase <= Verify;
                    end else index <= index + 1'b1;
                end
                Verify: if (complete_i) begin
                    if (rdata_i != expected) phase <= Fault;
                    else if (index == 2) phase <= Publish;
                    else index <= index + 1'b1;
                end
                Publish: if (complete_i) phase <= CheckSelect;
                CheckSelect: if (complete_i) begin
                    if (rdata_i == 2) phase <= Done;
                    else phase <= Fault;
                end
                Done: phase <= Closed;
                Closed: phase <= Closed;
                default: phase <= Fault;
            endcase
        end
    end

`ifdef FORMAL
    logic past_valid = 0;
    always @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!live);
        if (!authorized || fault_o) assert(!req_o && !write_o && !done_o && !ready_o);
        if (past_valid && live) begin
            if ($past(fault_o)) assert(fault_o);
            if (phase == Idle || phase == Drain) assert(index == 0 && prefix == 0);
            if (phase == Scan) assert(index <= 6 && {1'b0,prefix} <= index);
            // Neither the second bank nor the selector may hold data, whatever it is.
            if ($past(req_o && phase == Scan && complete_i && addr_o >= 3 && !(&rdata_i)))
                assert(phase == Fault);
            if (phase == Drain && $past(live && phase == Drain)) assert(elapsed == $past(elapsed) + 1'b1);
            if (phase == Program) assert(index <= 2 && index >= {1'b0,prefix});
            if (phase == Verify) assert(index <= 2);
            if (write_o) begin
                assert(job && req_o && (addr_o < 3 || addr_o == 6));
                if (addr_o == 6) assert(wdata_o == 2);
            end
            if (phase == Publish && !$past(phase == Publish))
                assert($past(phase == Verify && index == 2 && req_o &&
                             complete_i && rdata_i == expected));
            if (done_o) assert($past(req_o && phase == CheckSelect && complete_i && rdata_i == 2));
            if ($past(req_o && !complete_i) && req_o)
                assert({addr_o,write_o,wdata_o} == $past({addr_o,write_o,wdata_o}));
            cover(done_o && prefix == 0);
            cover(done_o && prefix == 3);
            cover(phase == Fault && $past(phase == Scan));
        end
    end
`endif
endmodule
`default_nettype wire
