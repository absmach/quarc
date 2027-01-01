// SPDX-License-Identifier: CERN-OHL-P-2.0
// Address translation and alternating sector journal for quarc_rot_flash.
`timescale 1ns/1ps
`default_nettype none
module quarc_rot_nor #(
    parameter integer AddrBits = 12,
    parameter logic [23:0] Base = 24'h100000
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire launch_i, erase_i, program_i, selector_i, bank_i,
    input wire [31:0] offset_i, data_i,
    output wire idle_o, done_o, error_o,
    output wire [31:0] data_o,
    output wire start_o, erase_o, program_o,
    output wire [23:0] address_o,
    output wire [31:0] payload_o,
    input wire idle_i, done_i, error_i,
    input wire [31:0] response_i
);
    localparam logic [31:0] Capacity = 32'd1 << AddrBits;
    localparam logic [31:0] Stride = (Capacity*4 + 4096) & 32'hfffff000;
    localparam logic [31:0] Journal = {8'd0,Base} + 2*Stride;
    localparam logic LayoutOK = AddrBits >= 1 && AddrBits <= 20 &&
        Base[11:0] == 0 && Journal <= 32'hffe000;
    typedef enum logic [3:0] {Drain, Ready, First, Second, Decode, ReadWord,
        EraseBank, WriteWord, EraseRecord, Blank, WriteRecord, Verify, Reply, Fault} state_t;
    state_t state;
    logic waiting, writing, update_allowed;
    logic [31:0] first, second, payload, result;
    logic [23:0] address, last_sector;
    wire live = cold_ni && rst_ni && !abort_i;
    // The generation's low bit identifies both the preferred bank and
    // the record sector. Complementary halves detect partial programming.
    wire valid_a = first[31:16] == ~first[15:0] && !first[16];
    wire valid_b = second[31:16] == ~second[15:0] && second[16];
    wire latest_b = valid_b && (!valid_a || second[31:16] > first[31:16]);
    wire [15:0] generation = latest_b ? second[31:16] : first[31:16];
    wire [15:0] successor = generation + 16'd1;
    wire adjacent = !valid_a || !valid_b ||
        (latest_b ? first[31:16] : second[31:16]) == generation - 16'd1;
    wire usable = (valid_a || valid_b) && adjacent;
    wire [23:0] base = Base + (bank_i ? Stride[23:0] : 0);
    wire operation = state == First || state == Second || state == ReadWord ||
        state == EraseBank || state == WriteWord || state == EraseRecord ||
        state == Blank || state == WriteRecord || state == Verify;
    assign idle_o = live && state == Ready && idle_i && !error_i && !done_i;
    assign done_o = live && state == Reply && !error_i && !done_i;
    assign error_o = live && state == Fault;
    assign data_o = done_o ? result : 0;
    assign start_o = live && operation && !waiting && idle_i && !done_i && !error_i && !launch_i;
    assign erase_o = start_o && (state == EraseBank || state == EraseRecord);
    assign program_o = start_o && (state == WriteWord || state == WriteRecord);
    assign address_o = address;
    assign payload_o = payload;

    always_ff @(posedge clk_i) begin
        if (!live) begin
            state <= Drain;
            waiting <= 0;
            writing <= 0;
            update_allowed <= 0;
            first <= 0;
            second <= 0;
            payload <= 0;
            result <= 0;
            address <= 0;
            last_sector <= 0;
        end else if (!LayoutOK || error_i || (launch_i && !idle_o) ||
                     (done_i && !waiting && state != Drain)) state <= Fault;
        else if (start_o) waiting <= 1;
        else if (waiting && done_i && state != Fault) begin
            waiting <= 0;
            case (state)
                First: begin
                    first <= response_i;
                    address <= Journal[23:0] + 24'd4096;
                    state <= Second;
                end
                Second: begin second <= response_i; state <= Decode; end
                ReadWord: begin result <= response_i; state <= Reply; end
                EraseBank: if (address == last_sector) state <= Reply;
                           else address <= address + 24'd4096;
                EraseRecord: state <= Blank;
                Blank: if (response_i == 32'hffffffff) state <= WriteRecord;
                       else state <= Fault;
                WriteWord, WriteRecord: state <= Verify;
                Verify: if (response_i == payload) state <= Reply; else state <= Fault;
                default: state <= Fault;
            endcase
        end else case (state)
            Drain: if (idle_i && !done_i) state <= Ready;
            Ready: if (launch_i) begin
                result <= 0;
                payload <= data_i;
                writing <= program_i;
                if (selector_i) begin
                    address <= Journal[23:0];
                    if (erase_i || offset_i != 0) state <= Fault;
                    else state <= First;
                end else if ((erase_i || program_i) && !update_allowed) state <= Fault;
                else if (offset_i > Capacity || (erase_i && (program_i || offset_i != 0)))
                    state <= Fault;
                else begin
                    address <= base + {offset_i[21:0],2'b00};
                    last_sector <= base + (Stride[23:0] - 24'd4096);
                    if (erase_i) state <= EraseBank;
                    else if (program_i) state <= WriteWord;
                    else state <= ReadWord;
                end
            end
            Decode: if (!writing) begin
                update_allowed <= usable && !(&generation);
                result <= usable ? (latest_b ? 2 : 1) : 0;
                state <= Reply;
            end else if (!usable || &generation || payload != (latest_b ? 1 : 2))
                state <= Fault;
            else begin
                address <= Journal[23:0] + (latest_b ? 24'd0 : 24'd4096);
                payload <= {successor,~successor};
                state <= EraseRecord;
            end
            Reply: state <= Ready;
            default: ;
        endcase
    end
`ifdef FORMAL
    // Any subset of the intended bit transitions can complete before power loss.
    (* anyconst *) logic [31:0] mask;
    wire [31:0] fresh = {successor,~successor};
    wire [31:0] torn = fresh | mask;
    wire [31:0] older = latest_b ? first : second;
    wire [31:0] partial_erase = older | mask;
    logic past_valid = 0;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        if (past_valid) begin
            if (torn[31:16] == ~torn[15:0]) assert(torn == fresh);
            if (older[31:16] == ~older[15:0] &&
                partial_erase[31:16] == ~partial_erase[15:0]) assert(partial_erase == older);
            if (state == EraseRecord || state == Blank || state == WriteRecord ||
                (state == Verify && address >= Journal[23:0])) begin
                assert(usable && generation != 16'hffff && payload == fresh);
                assert(address == Journal[23:0] + (latest_b ? 24'd0 : 24'd4096));
                assert(successor[0] != latest_b);
            end
            if (state == EraseBank) begin
                assert(address[11:0] == 0 && last_sector[11:0] == 0);
                assert(address <= last_sector && last_sector < Journal[23:0]);
            end
            if (state == EraseBank || state == WriteWord || state == ReadWord)
                assert(address >= Base && address < Journal[23:0]);
            if (state == WriteRecord && $past(state) != WriteRecord)
                assert($past(state == Blank && done_i && response_i == 32'hffffffff));
            if (!cold_ni || !rst_ni || abort_i) assert(!(start_o || idle_o || done_o || error_o));
            if ($past(!live)) assert(!update_allowed);
            if (state == EraseBank || state == WriteWord || (state == Verify && address < Journal[23:0]))
                assert(update_allowed && address < Journal[23:0]);
            if (update_allowed && !$past(update_allowed))
                assert($past(state == Decode && !writing && usable && !(&generation)));
            if (idle_o) assert(state == Ready && idle_i && !error_i && !done_i);
            if ($past(live && launch_i && state != Ready)) assert(state == Fault);
            if (start_o) assert(live && idle_i && !waiting && !done_i && !error_i);
            if (state == Fault) assert(!start_o && !done_o);
            cover(program_o && state == WriteRecord && latest_b);
            cover(program_o && state == WriteRecord && !latest_b);
        end
    end
`endif
endmodule
`default_nettype wire
