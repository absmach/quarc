// SPDX-License-Identifier: CERN-OHL-P-2.0
// Volatile staging window. A fresh reset and complete load are required
// for each image. Addresses are full word offsets from a fixed platform base.
`default_nettype none
`timescale 1ns/1ps
module quarc_rot_image #(
    parameter integer AddrBits = 12
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire start_i, load_grant_i,
    input wire [31:0] words_i,
    input wire [1:0] source_i,
    input wire valid_i, last_i,
    input wire [31:0] data_i,
    output wire ready_o, locked_o, fault_o,
    output wire [31:0] words_o,
    output wire [1:0] source_o,

    input wire rom_enable_i, app_enable_i,
    input wire read_i, fetch_i,
    input wire [31:0] offset_i,
    output wire valid_o, error_o,
    output wire [31:0] data_o
);
    localparam integer Depth = 1 << AddrBits;
    typedef enum logic [1:0] {Empty, Load, Locked, Fault} phase_t;
    phase_t phase;
`ifndef QUARC_ROT_STAGING_MACRO
    logic [31:0] memory [0:Depth-1];
`endif
    logic [AddrBits:0] count, length;
    logic [1:0] source;
    logic pending, was_fetch;
    logic [31:0] result;
    wire live = cold_ni && rst_ni && !abort_i;
    wire last_word = count == length - 1'b1;
    wire authorized = load_grant_i && !app_enable_i;
    assign ready_o = live && phase == Load && authorized && !start_i;
    wire write_word = ready_o && valid_i && last_i == last_word;
    assign locked_o = live && phase == Locked;
    assign fault_o = live && phase == Fault;
    assign words_o = locked_o ? 32'(length) : 0;
    assign source_o = locked_o ? source : 2'b11;

    // Reject aliasing before selecting RAM address bits. Check the original
    // requester's authorization again when returning synchronous read data.
    wire verifier = rom_enable_i && !app_enable_i;
    wire execution = app_enable_i && !rom_enable_i;
    wire accept = locked_o && read_i && offset_i < words_o &&
                  (fetch_i ? execution : verifier);
    assign error_o = live && read_i && !accept;
    assign valid_o = locked_o && pending && (was_fetch ? execution : verifier);
    assign data_o = valid_o ? result : 0;

`ifdef QUARC_ROT_STAGING_MACRO
    quarc_rot_staging_macro #(.AddrBits(AddrBits)) u_storage (
        .clk_i(clk_i), .write_i(write_word), .read_i(accept),
        .addr_i(write_word ? count[AddrBits-1:0] : offset_i[AddrBits-1:0]),
        .data_i(data_i), .data_o(result)
    );
`endif
    always_ff @(posedge clk_i) begin
`ifndef QUARC_ROT_STAGING_MACRO
        if (write_word) memory[count[AddrBits-1:0]] <= data_i;
        if (accept) result <= memory[offset_i[AddrBits-1:0]];
`endif
        pending <= accept;
        was_fetch <= accept && fetch_i;
        if (!live) begin
            phase <= Empty;
            count <= 0;
            length <= 0;
            source <= 3;
        end else case (phase)
            Empty: if (start_i) begin
                if (!authorized || words_i == 0 || words_i > Depth || source_i == 3)
                    phase <= Fault;
                else begin
                    length <= words_i[AddrBits:0];
                    source <= source_i;
                    phase <= Load;
                end
            end
            Load: begin
                if (!authorized || start_i || (valid_i && last_i != last_word))
                    phase <= Fault;
                else if (write_word) begin
                    count <= count + 1'b1;
                    if (last_word) phase <= Locked;
                end
            end
            // Ignore further loader traffic. Only reset/abort permits reuse.
            Locked: phase <= Locked;
            default: phase <= Fault;
        endcase
    end

`ifdef FORMAL
    // Follow an arbitrary slot from stream acceptance through either port.
    (* anyconst *) logic [AddrBits-1:0] slot;
    logic [31:0] accepted_word;
    logic written, past_valid = 0;
    always @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!live);
        if (!live) written <= 0;
        else if (write_word && count == {1'b0,slot}) begin
            written <= 1;
            accepted_word <= data_i;
        end
        if (!live) assert(!ready_o && !locked_o && !valid_o && !write_word);
        if (!valid_o) assert(data_o == 0);
        if (past_valid && live) begin
            if (phase == Empty) assert(count == 0 && !written);
            if (phase == Load || phase == Locked) begin
                assert(length != 0 && length <= Depth && source != 3);
                assert(written == ({1'b0,slot} < count));
`ifndef QUARC_ROT_STAGING_MACRO
                if (written) assert(memory[slot] == accepted_word);
`endif
            end
            if (phase == Load) assert(count < length);
            if (locked_o) assert(count == length && !write_word && !ready_o);
            if ($past(locked_o)) begin
                assert(locked_o && words_o == $past(words_o) && source_o == $past(source_o));
            end
            if ($past(fault_o)) assert(fault_o);
            if (read_i && rom_enable_i == app_enable_i) assert(error_o);
            if (read_i && !locked_o) assert(error_o);
            if (valid_o) assert(rom_enable_i != app_enable_i && app_enable_i == $past(fetch_i));
            if (valid_o) begin
                assert($past(accept) && $past(offset_i) < words_o);
                assert($past(fetch_i) ? execution : verifier);
                if ($past(offset_i) == 32'(slot)) assert(written && data_o == accepted_word);
            end
            cover(locked_o && words_o == Depth && valid_o && was_fetch);
            cover(locked_o && valid_o && !was_fetch);
            cover(fault_o);
        end
    end
`endif
endmodule
`default_nettype wire
