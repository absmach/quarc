// SPDX-License-Identifier: CERN-OHL-P-2.0
`timescale 1ns/1ps
`default_nettype none
// Private A/B storage sequencer. The trusted supervisor owns authentication,
// deadlines, exclusion and the policy decision to publish a verified slot.
module quarc_rot_slots #(
    parameter integer AddrBits = 12
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    output wire ready_o, fault_o, preferred_o,
    input wire start_i, install_i, grant_i,
    input wire [31:0] words_i,
    input wire valid_i, last_i,
    input wire [31:0] data_i,
    output wire ready_data_o,
    // Output to quarc_rot_image. Begin with a fresh, empty window.
    output wire load_o, push_o, last_o,
    output wire [31:0] words_o, data_o,
    output wire [1:0] source_o,
    input wire load_ready_i, locked_i, image_fault_i,
    output wire staged_o, published_o,
    input wire publish_i, confirmed_i,
    input wire [1:0] confirmed_source_i,
    // Private logical NVM port. Word zero is the atomic selector.
    output wire req_o, write_o,
    output wire [31:0] addr_o, wdata_o,
    input wire idle_i, done_i, error_i,
    input wire [31:0] rdata_i
);
    localparam logic [31:0] Capacity = 32'd1 << AddrBits;
    typedef enum logic [3:0] {Drain, Sense, Idle, Clear, Receive, Store,
        Seal, Header, BeginLoad, Stream, CheckLock, Staged, Publish,
        CheckSelect, Finished, Fault} state_t;
    state_t state;
    logic active, installing;
    logic [31:0] length, index, buffer_q;
    wire slot = active ^ installing;
    wire [31:0] base = slot ? Capacity + 2 : 1;
    wire [31:0] selector = slot ? 32'd2 : 32'd1;
    wire live = cold_ni && rst_ni && !abort_i;
    wire transfer = state == Sense || state == Clear || state == Store ||
        state == Seal || state == Header || state == Stream ||
        state == Publish || state == CheckSelect;
    wire session = state != Drain && state != Sense && state != Idle && state != Fault;
    wire sealed = state == Staged || state == Publish || state == CheckSelect || state == Finished;
    wire authorized = installing && confirmed_i && confirmed_source_i == source_o;
    wire invalid = error_i || (session && (!grant_i || image_fault_i)) ||
        (sealed && !locked_i) || ((state == Publish || state == CheckSelect) && !authorized) ||
        (start_i && state != Idle) || (publish_i && (state != Staged || !authorized));
    wire enable = live && !invalid;
    assign fault_o = live && (invalid || state == Fault);
    assign ready_o = enable && state == Idle;
    assign preferred_o = state == Finished ? slot : active;
    assign ready_data_o = enable && state == Receive;
    assign source_o = {1'b0,slot};
    assign words_o = length;
    assign load_o = enable && state == BeginLoad;
    assign push_o = req_o && state == Stream && done_i;
    assign last_o = push_o && index == length;
    assign data_o = push_o ? rdata_i : 0;
    assign staged_o = enable && state == Staged;
    assign published_o = enable && state == Finished;
    assign req_o = enable && transfer && (state != Stream || load_ready_i);
    assign write_o = req_o && (state == Clear || state == Store || state == Seal || state == Publish);
    assign addr_o = state == Sense || state == Publish || state == CheckSelect ? 0 :
                    state == Store || state == Stream ? base + index : base;
    assign wdata_o = !write_o ? 0 : state == Store ? buffer_q :
                     state == Seal ? length : state == Publish ? selector : 0;

    always_ff @(posedge clk_i) begin
        if (!live) begin
            state <= Drain;
            active <= 0;
            installing <= 0;
            length <= 0;
            index <= 0;
            buffer_q <= 0;
        end else if (invalid || (done_i && !req_o && state != Drain))
            state <= Fault;
        else case (state)
            Drain: if (idle_i && !done_i) state <= Sense;
            Sense: if (done_i) begin
                active <= rdata_i == 2;
                if (rdata_i == 1 || rdata_i == 2) state <= Idle; else state <= Fault;
            end
            Idle: if (start_i) begin
                installing <= install_i;
                length <= words_i;
                index <= 1;
                if (!grant_i || locked_i || image_fault_i ||
                    (install_i && (words_i == 0 || words_i > Capacity))) state <= Fault;
                else if (install_i) state <= Clear; else state <= Header;
            end
            Clear: if (done_i) state <= Receive;
            Receive: if (valid_i) begin
                buffer_q <= data_i;
                if (last_i == (index == length)) state <= Store; else state <= Fault;
            end
            Store: if (done_i) begin
                if (index == length) state <= Seal;
                else begin index <= index + 1; state <= Receive; end
            end
            Seal: if (done_i) state <= Header;
            Header: if (done_i) begin
                if (rdata_i == 0 || rdata_i > Capacity || (installing && rdata_i != length))
                    state <= Fault;
                else begin length <= rdata_i; index <= 1; state <= BeginLoad; end
            end
            BeginLoad: state <= Stream;
            Stream: if (!load_ready_i) state <= Fault;
                    else if (done_i) begin
                        if (index == length) state <= CheckLock;
                        else index <= index + 1;
                    end
            CheckLock: if (locked_i) state <= Staged; else state <= Fault;
            Staged: if (publish_i) state <= Publish;
            Publish: if (done_i) state <= CheckSelect;
            CheckSelect: if (done_i) begin
                if (rdata_i == selector) state <= Finished;
                else state <= Fault;
            end
            Finished: state <= Finished;
            default: state <= Fault;
        endcase
    end

`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        if (past_valid) begin
            if (state == Clear || state == BeginLoad || state == Receive ||
                state == Store || state == Stream) begin
                assert(index > 0 && index <= length && length <= Capacity);
            end
            if (state == Clear || state == Receive || state == Store || state == Seal ||
                state == Publish || state == CheckSelect || state == Finished)
                assert(installing);
            if (write_o) begin
                assert(live && grant_i && installing && !fault_o);
                if (addr_o == 0) begin
                    assert(state == Publish && locked_i && authorized);
                    assert(wdata_o == (active ? 1 : 2));
                end else if (active) assert(addr_o <= Capacity+1);
                else assert(addr_o >= Capacity+2 && addr_o <= 2*Capacity+2);
            end
            if (published_o && $past(state) != Finished)
                assert($past(state == CheckSelect && done_i && rdata_i == selector));
            if (state == Publish && $past(state) != Publish)
                assert($past(staged_o && publish_i && authorized));
            if (!cold_ni || !rst_ni || abort_i)
                assert(!(req_o || staged_o || published_o || push_o || load_o || ready_o || fault_o));
            if ($past(live && done_i && !req_o && state != Drain)) assert(state == Fault || !live);
            if ($past(live && state == Idle && start_i && (!grant_i || locked_i || image_fault_i)))
                assert(state == Fault);
            if (live && (staged_o || state == Publish || state == CheckSelect || state == Finished) &&
                (!locked_i || !grant_i || image_fault_i)) assert(fault_o);
            if (state == Sense && $past(state) != Sense) assert($past(idle_i && !done_i));
            if (ready_o) assert(preferred_o == active);
            if (published_o) assert(preferred_o == source_o[0] && preferred_o != active);
            if (live && state == Sense && !error_i && !start_i && !publish_i) assert(!fault_o);
            if (!live || fault_o) assert(!(req_o || staged_o || published_o || push_o));
            cover(published_o && preferred_o);
            cover(published_o && !preferred_o);
        end
    end
`endif
endmodule
`default_nettype wire
