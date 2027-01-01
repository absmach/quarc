// SPDX-License-Identifier: CERN-OHL-P-2.0
// Private slot port to two independent erase regions and an atomic selector.
`timescale 1ns/1ps
`default_nettype none
module quarc_rot_flash #(
    parameter integer AddrBits = 12,
    parameter integer TimeoutBits = 25
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire grant_i, repair_i,
    input wire req_i, write_i,
    input wire [31:0] addr_i, wdata_i,
    output wire idle_o, done_o, error_o,
    output wire [31:0] rdata_o,
    // One-cycle command. Selector operations use separate atomic storage.
    output wire launch_o, erase_o, program_o, selector_o, bank_o,
    output wire [31:0] offset_o, data_o,
    input wire idle_i, done_i, error_i,
    input wire [31:0] data_i
);
    localparam logic [31:0] Capacity = 32'd1 << AddrBits;
    typedef enum logic [1:0] {Drain, Ready, Busy, Fault} state_t;
    state_t state;
    logic [TimeoutBits-1:0] elapsed;
    logic sensed, needs_repair, target, erased, sealed, switched;
    logic [31:0] count, address, payload;
    logic writing;
    wire live = cold_ni && rst_ni && !abort_i;
    wire bank = addr_i >= Capacity + 2;
    wire selector = addr_i == 0;
    wire [31:0] offset = selector ? 0 : addr_i - (bank ? Capacity + 2 : 1);
    wire erase = !selector && offset == 0 && wdata_i == 0;
    wire legal_write = sensed && grant_i && (!needs_repair || repair_i) && !switched &&
        (selector ? sealed && wdata_i == (target ? 2 : 1) :
         bank == target && !sealed && (erase ? !erased :
         erased && (offset == 0 ? count != 0 && wdata_i == count : offset == count + 1)));
    wire invalid = addr_i > 2*Capacity + 2 || (!sensed && !selector) ||
                   (write_i && !legal_write);
    wire changed = !req_i || addr_i != address || write_i != writing ||
                   (writing && wdata_i != payload);
    wire expired = &elapsed;
    assign idle_o = live && state == Ready && idle_i && !done_i && !error_i;
    assign launch_o = idle_o && req_i && !invalid && !expired;
    assign erase_o = launch_o && write_i && erase;
    assign program_o = launch_o && write_i && !erase;
    assign selector_o = launch_o && selector;
    assign bank_o = launch_o && bank;
    assign offset_o = launch_o ? offset : 0;
    assign data_o = program_o ? wdata_i : 0;
    assign done_o = live && state == Busy && done_i && !error_i && !expired &&
                    !changed && !invalid;
    assign rdata_o = done_o && !writing ? data_i : 0;
    // Register the fault to avoid feedback through the slot request gate.
    assign error_o = live && state == Fault;

    always_ff @(posedge clk_i) begin
        if (!live) begin
            state <= Drain;
            elapsed <= 0;
            sensed <= 0;
            needs_repair <= 0;
            target <= 0;
            erased <= 0;
            sealed <= 0;
            switched <= 0;
            count <= 0;
            address <= 0;
            payload <= 0;
            writing <= 0;
        end else if (expired || (state != Drain && error_i)) state <= Fault;
        else begin
            if ((state == Ready && !req_i) || done_o) elapsed <= 0;
            else elapsed <= elapsed + 1'b1;
            case (state)
                Drain: if (idle_i && !done_i && !error_i) begin
                    state <= Ready;
                    elapsed <= 0;
                end
                Ready: if (done_i || (req_i && invalid)) state <= Fault;
                else if (launch_o) begin
                    address <= addr_i;
                    payload <= wdata_i;
                    writing <= write_i;
                    state <= Busy;
                end
                Busy: if (changed || invalid) state <= Fault;
                else if (done_i) begin
                    state <= Ready;
                    if (!sensed) begin
                        sensed <= 1;
                        target <= data_i != 2;
                        needs_repair <= data_i != 1 && data_i != 2;
                        if (data_i != 1 && data_i != 2 && !repair_i) state <= Fault;
                    end else if (writing) begin
                        if (selector) switched <= 1;
                        else if (erase) erased <= 1;
                        else if (offset == 0) sealed <= 1;
                        else count <= count + 1;
                    end
                end
                default: state <= Fault;
            endcase
        end
    end
`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        if (past_valid) begin
            if (launch_o) begin
                assert(live && idle_i && !done_i && !error_i && req_i);
                assert(offset_o <= Capacity);
                if (!sensed) assert(selector_o && !write_i);
            end
            if (erase_o || program_o) begin
                if (needs_repair) assert(repair_i);
                assert(launch_o && sensed && grant_i && !switched);
                if (selector_o) assert(program_o && sealed && data_o == (target ? 2 : 1));
                else begin
                    assert(bank_o == target && !sealed);
                    if (erase_o) assert(!erased && offset_o == 0);
                    else assert(erased && (offset_o == 0 ? count != 0 && data_o == count :
                                          offset_o == count + 1));
                end
            end
            if (done_o) assert(live && done_i && !error_i && req_i && !changed && !launch_o);
            if ($past(!live)) assert(!sensed && !erased && !sealed && !switched);
            if ($past(done_o && !sensed)) assert(sensed && target == ($past(data_i) != 2));
            if (!cold_ni || !rst_ni || abort_i) assert(!(idle_o || launch_o || done_o || error_o));
            if (state == Ready && $past(state == Drain)) assert($past(idle_i && !done_i && !error_i));
            if ($past(done_o && writing && address == 0) && live) assert(switched);
            if (done_o) assert({addr_i,write_i} == {address,writing} && (!writing || wdata_i == payload));
            if ($past(live && sensed)) assert(sensed && target == $past(target));
            if ($past(live && state == Fault)) assert(state == Fault);
            cover(erase_o && bank_o);
            cover(program_o && selector_o && data_o == 1);
        end
    end
`endif
endmodule
`default_nettype wire
