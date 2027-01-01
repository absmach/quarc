// SPDX-License-Identifier: CERN-OHL-P-2.0
// Standard 1-1-1 SPI, mode 0. One 4-byte word or 4 KiB sector per operation.
`timescale 1ns/1ps
`default_nettype none
module quarc_rot_spi_nor #(
    parameter integer TimeoutBits = 25
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire start_i, erase_i, program_i,
    input wire [23:0] address_i,
    input wire [31:0] payload_i,
    output wire idle_o, done_o, error_o,
    output wire [31:0] response_o,
    output wire cs_no, sck_o, mosi_o,
    input wire miso_i
);
    typedef enum logic [3:0] {Idle, Poll, Enable, Check, Command, Finish, Reply, Fault} state_t;
    state_t state;
    logic [TimeoutBits-1:0] elapsed;
    logic erase, program_word, high, shifting;
    // W25Q needs 50 ns deselected after a write. Hold four clocks, 80 ns at 50 MHz.
    logic [1:0] rest;
    logic [23:0] address;
    logic [31:0] payload, rx;
    logic [63:0] tx;
    logic [6:0] remaining;
    wire live = cold_ni && rst_ni && !abort_i;
    wire expired = &elapsed;
    assign cs_no = !live || !shifting;
    assign sck_o = !cs_no && high;
    assign mosi_o = !cs_no && tx[63];
    assign idle_o = live && state == Idle;
    assign done_o = live && state == Reply;
    assign error_o = live && state == Fault;
    assign response_o = done_o && !erase && !program_word ? rx : 0;

    always_ff @(posedge clk_i) begin
        if (!live) begin
            state <= Idle;
            rest <= 3;
            shifting <= 0;
            high <= 0;
            elapsed <= 0;
            remaining <= 0;
            tx <= 0;
            rx <= 0;
            erase <= 0;
            program_word <= 0;
            address <= 0;
            payload <= 0;
        end else if ((start_i && state != Idle) || (expired && state != Reply)) begin
            state <= Fault;
            shifting <= 0;
            high <= 0;
        end else begin
            if (state == Idle || state == Reply) elapsed <= 0;
            else elapsed <= elapsed + 1'b1;
            if (shifting) rest <= 3; else if (rest != 0) rest <= rest - 1'b1;
            if (shifting) begin
                high <= !high;
                if (!high) rx <= {rx[30:0],miso_i};
                else begin
                    tx <= {tx[62:0],1'b0};
                    remaining <= remaining - 1'b1;
                    if (remaining == 1) begin
                        shifting <= 0;
                        case (state)
                            Poll: if (!rx[0]) begin
                                if (erase || program_word) state <= Enable;
                                else state <= Command;
                            end
                            Enable: state <= Check;
                            Check: if (rx[1:0] == 2'b10) state <= Command;
                                   else state <= Fault;
                            Command: if (erase || program_word) state <= Finish;
                                     else state <= Reply;
                            Finish: if (!rx[0]) begin
                                if (rx[1]) state <= Fault; else state <= Reply;
                            end
                            default: state <= Fault;
                        endcase
                    end
                end
            end else if (rest == 0 || state == Idle || state == Reply) case (state)
                Idle: if (start_i) begin
                    erase <= erase_i;
                    program_word <= program_i;
                    address <= address_i;
                    payload <= payload_i;
                    if ((erase_i && program_i) || address_i[1:0] != 0 ||
                        (erase_i && address_i[11:0] != 0)) state <= Fault;
                    else state <= Poll;
                end
                Poll, Check, Finish: begin
                    tx <= {8'h05,56'd0};
                    remaining <= 16;
                    shifting <= 1;
                end
                Enable: begin
                    tx <= {8'h06,56'd0};
                    remaining <= 8;
                    shifting <= 1;
                end
                Command: begin
                    tx <= {erase ? 8'h20 : program_word ? 8'h02 : 8'h03,
                           address,program_word ? payload : 32'd0};
                    remaining <= erase ? 32 : 64;
                    shifting <= 1;
                end
                Reply: state <= Idle;
                default: state <= Fault;
            endcase
        end
    end
`ifdef FORMAL
    logic past_valid = 0;
    logic [2:0] deselected = 0;
    wire down = !cold_ni || !rst_ni || abort_i;
    wire change = erase || program_word;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!cs_no) deselected <= 0;
        else if (deselected != 4) deselected <= deselected + 1'b1;
        if (past_valid && $past(cs_no) && !cs_no) assert(deselected == 4);
        if (!past_valid) assume(!cold_ni);
        if (past_valid) begin
            if (down) assert(cs_no && !sck_o && !mosi_o && !idle_o && !done_o && !error_o);
            if (idle_o || done_o || error_o) assert(cs_no && !sck_o);
            if (cs_no) assert(!sck_o && !mosi_o);
            if (shifting) assert(remaining != 0 && state != Idle && state != Reply && state != Fault);
            // A data command follows a ready device and, for writes, a set enable latch.
            if (state == Enable && $past(state) != Enable)
                assert($past(state == Poll && shifting && !rx[0]) && change);
            if (state == Check && $past(state) != Check) assert($past(state) == Enable);
            if (state == Command && $past(state) != Command)
                assert(change ? $past(state == Check && rx[1:0] == 2) : $past(state == Poll && !rx[0]));
            if (!cs_no && state != Command) assert(!(tx[63:56] == 8'h20 && remaining > 16));
            // Writes reply only after the device reports idle with its latch cleared.
            if (done_o) assert($past(change) ? $past(state == Finish && rx[1:0] == 0) :
                                               $past(state == Command));
            if (response_o != 0) assert(done_o && !change);
            if (state != Idle && $past(state) != Idle)
                assert({erase,program_word,address,payload} == $past({erase,program_word,address,payload}));
            if ($past(!down && state == Idle && start_i && ((erase_i && program_i) ||
                      address_i[1:0] != 0 || (erase_i && address_i[11:0] != 0))) && !down) assert(error_o);
            if ($past(!down && start_i && state != Idle) && !down) assert(error_o);
            if ($past(!down && error_o) && !down) assert(error_o);
            cover(state == Enable);
        end
    end
`endif
endmodule
`default_nettype wire
