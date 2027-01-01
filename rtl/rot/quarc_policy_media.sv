// SPDX-License-Identifier: CERN-OHL-P-2.0
// Exclusive controller for a seven-word, independently rewritable NVM macro.
`default_nettype none
`timescale 1ns/1ps
module quarc_policy_media (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire req_i, write_i,
    input wire [2:0] addr_i,
    input wire [31:0] wdata_i,
    output wire idle_o, done_o, error_o,
    output wire [31:0] rdata_o,

    input wire access_i, program_i,
    output wire start_o, program_o,
    output wire [2:0] index_o,
    output wire [41:0] code_o,
    input wire quiet_i, complete_i, fault_i,
    input wire [41:0] code_i
);
    // Shortened extended Hamming code. Work in inverted polarity so erased
    // media is itself a codeword. Reserve tag 7 for the erased state.
    function automatic [41:0] encode(input logic [2:0] tag, input logic [31:0] data);
        logic [34:0] payload;
        logic [5:0] parity;
        integer bitno;
        begin
            payload = ~{tag,data};
            parity = 0;
            bitno = 0;
            for (integer pos=1; pos<=41; pos=pos+1) begin
                if ((pos & (pos-1)) != 0) begin
                    if (payload[bitno]) parity = parity ^ pos[5:0];
                    bitno = bitno+1;
                end
            end
            encode = ~{^{parity,payload},parity,payload};
        end
    endfunction

    typedef enum logic [2:0] {Drain, Ready, Busy, Reply, Failed} state_t;
    state_t state;
    logic [2:0] address;
    logic writing;
    logic [31:0] data;
    wire live = cold_ni && rst_ni && !abort_i;
    wire allowed = access_i && !fault_i;
    wire legal = addr_i != 7 && (!write_i || (program_i &&
                 (addr_i != 6 || wdata_i == 1 || wdata_i == 2)));
    wire held = req_i && write_i == writing && addr_i == address &&
                (!writing || (program_i && data == wdata_i));
    wire intact = (&code_i) || code_i == encode(address,code_i[31:0]);

    // The macro accepts exactly one pulse, then owns the operation even
    // across reset. Its registered quiet indication fences old completions.
    assign idle_o = live && state == Ready && allowed && quiet_i && !complete_i;
    assign start_o = idle_o && req_i && legal;
    assign program_o = start_o && write_i;
    assign index_o = start_o ? addr_i : 0;
    assign code_o = program_o ? encode(addr_i,wdata_i) : 0;
    assign error_o = live && (state == Failed || !allowed ||
                     (complete_i && state != Drain && state != Busy));
    // Respond to the captured command independently of the client's
    // combinational request qualification (which itself observes done).
    assign done_o = live && state == Reply && !error_o && (!writing || program_i);
    assign rdata_o = done_o && !writing ? data : 0;

    always_ff @(posedge clk_i) begin
        if (!live) begin
            state <= Drain;
            address <= 0;
            writing <= 0;
            data <= 0;
        end else if (error_o) state <= Failed;
        else case (state)
            Drain: if (quiet_i && !complete_i) state <= Ready;
            Ready: if (req_i && !legal) state <= Failed;
                   else if (start_o) begin
                       state <= Busy;
                       address <= addr_i;
                       writing <= write_i;
                       data <= wdata_i;
                   end
            Busy: if (!held) state <= Failed;
                  else if (complete_i) begin
                      if (!writing && !intact) state <= Failed;
                      else begin
                          if (!writing) data <= code_i[31:0];
                          state <= Reply;
                      end
                  end
            Reply: if (held) state <= Ready; else state <= Failed;
            default: state <= Failed;
        endcase
    end

`ifdef FORMAL
    logic past_valid = 0;
    always @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        if (!live || !allowed) assert(!(start_o || done_o || idle_o));
        if (start_o) begin
            assert(quiet_i && !complete_i && req_i && index_o < 7);
            assert(index_o == addr_i && program_o == write_i);
        end
        if (program_o) begin
            assert(start_o && access_i && program_i && code_o[34:0] == {addr_i,wdata_i});
            if (index_o == 6) assert(wdata_i == 1 || wdata_i == 2);
        end
        if (!done_o || writing) assert(rdata_o == 0);
        if (past_valid) begin
            if (!$past(live)) assert(state == Drain);
            if ($past(error_o)) assert(state == Failed);
            if ($past(start_o)) assert(state == Busy);
            if ($past(state == Busy && live && !complete_i))
                assert(state == Busy || state == Failed);
            if (done_o) begin
                assert(access_i && !fault_i && (!writing || program_i));
                assert(!start_o && !error_o);
                assert($past(state == Busy && complete_i && held && live && !error_o));
                assert(address == $past(addr_i) && writing == $past(write_i));
                if (!writing) begin
                    assert($past(intact));
                    assert(rdata_o == $past(code_i[31:0]));
                end
            end
            cover(done_o && writing && address == 6);
            cover(done_o && !writing && rdata_o == 9);
        end
    end
`endif
endmodule
`default_nettype wire
