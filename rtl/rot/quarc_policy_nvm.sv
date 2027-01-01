// SPDX-License-Identifier: CERN-OHL-P-2.0
// Private protected word port. The backend must provide exclusive ownership,
// durable completion, atomic selector replacement and replay protection.
`default_nettype none
`timescale 1ns/1ps
module quarc_policy_nvm #(
    parameter integer TimeoutBits = 20
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    output wire storage_valid_o, storage_error_o, program_ack_o,
    output logic [67:0] bank0_o, bank1_o,
    output logic [1:0] selector_o,
    input wire [1:0] bank_we_i, selector_data_i,
    input wire selector_we_i,
    input wire [67:0] bank_data_i,

    // Hold each transfer until done. Consecutive transfers may be adjacent.
    output wire req_o, write_o,
    output wire [2:0] addr_o,
    output wire [31:0] wdata_o,
    input wire idle_i, done_i, error_i,
    input wire [31:0] rdata_i
);
    typedef enum logic [3:0] {Drain, LoadSelect, LoadBank, Idle, Program,
        Verify, AckBank, Publish, CheckSelect, AckSelect, Fault} phase_t;
    phase_t phase;
    logic [TimeoutBits-1:0] elapsed;
    logic [1:0] index;
    logic [67:0] pending;
    logic [63:0] sensed;
    logic staged;
    wire live = cold_ni && rst_ni && !abort_i;
    wire loading = phase == LoadSelect || phase == LoadBank;
    wire programming = phase == Program || phase == Verify || phase == AckBank;
    wire publishing = phase == Publish || phase == CheckSelect || phase == AckSelect;
    wire bank_request = !selector_we_i && bank_we_i == selector_o;
    wire select_request = selector_we_i && bank_we_i == 0 &&
                          selector_data_i == ~selector_o && staged;
    wire held = (!programming || bank_request) && (!publishing || select_request) &&
                (!(programming || publishing) || pending == bank_data_i);
    wire transfer = loading || phase == Program || phase == Verify ||
                    phase == Publish || phase == CheckSelect;
    wire select_word = phase == LoadSelect || phase == Publish || phase == CheckSelect;
    wire bank = phase == LoadBank ? selector_o[0] : !selector_o[0];
    wire [31:0] word_data = index == 0 ? pending[31:0] :
                            index == 1 ? pending[63:32] : {28'b0,pending[67:64]};
    wire [67:0] record = {rdata_i[3:0],sensed[63:0]};
    wire timeout = &elapsed && (phase == Drain || transfer);
    wire stray = done_i && !transfer && phase != Drain;
    assign storage_error_o = live && (phase == Fault || error_i || timeout || stray);
    assign storage_valid_o = live && !storage_error_o && phase != Drain && !loading;
    assign req_o = live && transfer && held && !timeout && !error_i;
    assign write_o = req_o && (phase == Program || phase == Publish);
    assign addr_o = select_word ? 3'd6 : (bank ? 3'd3 : 3'd0) + {1'b0,index};
    assign wdata_o = !write_o ? 0 : select_word ? {30'b0,~selector_o} : word_data;
    assign program_ack_o = storage_valid_o && held && !done_i &&
                           (phase == AckBank || phase == AckSelect);

    always_ff @(posedge clk_i) begin
        if (!live) begin
            phase <= Drain;
            elapsed <= 0;
            staged <= 0;
            index <= 0;
            selector_o <= 0;
            bank0_o <= 0;
            bank1_o <= 0;
            pending <= 0;
            sensed <= 0;
        end else begin
            if (phase == Drain || (transfer && !done_i)) elapsed <= elapsed + 1'b1;
            else elapsed <= 0;
            if (storage_error_o || !held)
                phase <= Fault;
            else case (phase)
                // Never associate a response from the previous epoch with a new read.
                Drain: if (idle_i && !done_i) begin
                    elapsed <= 0;
                    phase <= LoadSelect;
                end
                LoadSelect: if (done_i) begin
                    if (rdata_i != 1 && rdata_i != 2) phase <= Fault;
                    else begin
                        selector_o <= rdata_i[1:0];
                        phase <= LoadBank;
                    end
                end
                LoadBank: if (done_i) begin
                    if (index == 2) begin
                        index <= 0;
                        if (rdata_i[31:4] != 0 || record[67:34] != ~record[33:0] ||
                            record[31:0] == 0) phase <= Fault;
                        else begin
                            if (bank) bank1_o <= record;
                            else bank0_o <= record;
                            phase <= Idle;
                        end
                    end else begin
                        if (index == 0) sensed[31:0] <= rdata_i;
                        else sensed[63:32] <= rdata_i;
                        index <= index + 1'b1;
                    end
                end
                Idle: if (|bank_we_i || selector_we_i) begin
                    if (bank_request && !staged && bank_data_i[67:34] == ~bank_data_i[33:0] &&
                        bank_data_i[31:0] != 0) begin
                        pending <= bank_data_i;
                        phase <= Program;
                    end else if (select_request && bank_data_i == pending) phase <= Publish;
                    else phase <= Fault;
                end
                Program, Verify: if (done_i) begin
                    if (phase == Verify && rdata_i != word_data) phase <= Fault;
                    else if (index != 2) index <= index + 1'b1;
                    else begin
                        index <= 0;
                        if (phase == Program) phase <= Verify;
                        else phase <= AckBank;
                    end
                end
                AckBank: begin
                    if (bank) bank1_o <= pending;
                    else bank0_o <= pending;
                    staged <= 1;
                    phase <= Idle;
                end
                Publish: if (done_i) phase <= CheckSelect;
                CheckSelect: if (done_i) begin
                    if (rdata_i == {30'b0,~selector_o}) phase <= AckSelect;
                    else phase <= Fault;
                end
                AckSelect: begin
                    selector_o <= ~selector_o;
                    staged <= 0;
                    phase <= Idle;
                end
                default: phase <= Fault;
            endcase
        end
    end

`ifdef FORMAL
    logic past_valid = 0;
    always @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!live);
        if (!live || storage_error_o)
            assert(!req_o && !write_o && !program_ack_o && !storage_valid_o);
        if (past_valid && live) begin
            assert(index <= 2);
            if (phase == LoadBank || storage_valid_o) assert(^selector_o);
            if (phase != Fault) begin
                if (staged) begin
                    assert(phase == Idle || publishing);
                    assert((selector_o[0] ? bank0_o : bank1_o) == pending);
                end
                if (publishing) assert(staged);
                if (phase != LoadBank && phase != Program && phase != Verify) assert(index == 0);
            end
            if (write_o) begin
                assert(storage_valid_o && req_o && bank_data_i == pending);
                if (addr_o == 6) begin
                    assert(staged && selector_we_i && !bank_we_i);
                    assert(wdata_o == {30'b0,~selector_o});
                    assert((selector_o[0] ? bank0_o : bank1_o) == pending);
                end else begin
                    assert(addr_o < 6 && (addr_o < 3) == selector_o[0]);
                    assert(!staged && bank_we_i == selector_o && !selector_we_i);
                end
            end
            if (program_ack_o) begin
                assert(!req_o && $past(req_o && !write_o && done_i));
                if (selector_we_i) begin
                    assert($past(addr_o == 6 && rdata_i == {30'b0,~selector_o}));
                end else begin
                    assert($past(index == 2 && rdata_i == word_data));
                end
            end
            if ($past(storage_error_o)) assert(storage_error_o);
            if ($past(req_o && !done_i) && req_o)
                assert({addr_o,write_o,wdata_o} == $past({addr_o,write_o,wdata_o}));
            if ($past(storage_valid_o) && storage_valid_o &&
                selector_o != $past(selector_o))
                assert($past(program_ack_o && selector_we_i));
            cover(program_ack_o && selector_we_i && selector_o == 2);
            cover(program_ack_o && selector_we_i && selector_o == 1);
        end
    end
`endif
endmodule
`default_nettype wire
