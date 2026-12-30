// SPDX-License-Identifier: CERN-OHL-P-2.0
// Public transport only. One complete request, then one complete response.
// No command execution, CPU bus or private key interface. See docs/se-spi.md.
`default_nettype none
`timescale 1ns/1ps
module quarc_se_spi (
    input wire clk, rst_n, enable,
    input wire cs_n, sck, mosi,
    output wire miso, miso_oe,

    output wire rx_valid, rx_last,
    output wire [7:0] rx_kind, rx_data,
    output wire [12:0] rx_length,
    input wire rx_ready,
    input wire tx_valid, tx_last, reject,
    input wire [7:0] tx_data,
    output wire tx_ready
);
    localparam logic [12:0] MaxBytes = 5261;
    localparam logic [7:0] Poll = 8'h10, Fetch = 8'h1f;
    localparam logic [7:0] Ready = 8'h10, Busy = 8'h11, Reply = 8'h12,
                           Rejected = 8'h1e, Malformed = 8'h1f;
    function automatic logic valid_length(input logic [7:0] kind, input logic [15:0] size);
        case (kind)
            8'h11: valid_length = size == 32;
            8'h12: valid_length = size == 1088;
            8'h13: valid_length = size == 5261;
            8'h14: valid_length = size == 16;
            8'h15: valid_length = size >= 28 && size <= 4124;
            default: valid_length = 0;
        endcase
    endfunction

    // Both supported modes sample on rising SCK and launch on falling SCK.
    (* async_reg = "true" *) logic [2:0] meta, sync;
    logic cs_q, sck_q, polarity, active, armed;
    logic [2:0] settled;
    wire selected = !sync[2];
    wire rise = !sck_q && sync[1];
    wire fall = sck_q && !sync[1];
    wire live = rst_n && enable;
    always_ff @(posedge clk) begin
        meta <= {cs_n,sck,mosi};
        sync <= meta;
        cs_q <= sync[2];
        sck_q <= sync[1];
        settled <= live ? {settled[1:0],1'b1} : 0;
    end

    typedef enum logic [2:0] {Empty, Prefetch, Send, Receive, Full, Error} phase_t;
    phase_t phase;
    logic [7:0] kind, opcode, status;
    logic [12:0] length, index, count, reply_size;
    logic [15:0] declared;
    logic [2:0] bits;
    logic [6:0] shift;
    logic bad, malformed, out_bit;
    wire [7:0] octet = {shift,sync[0]};
    wire octet_done = live && active && selected && rise && bits == 7;
    wire finish = active && !selected;
    wire exact = !bad && bits == 0 && sync[1] == polarity && count >= 3;
    wire idle_snapshot = status == Ready || status == Malformed;
    wire submit = exact && idle_snapshot && valid_length(opcode,declared) &&
                  count == declared[12:0] + 13'd3;
    wire consume = exact && (status == Reply || status == Rejected) &&
                   opcode == Fetch && count == reply_size + 13'd3;

    // A single public RAM changes direction only after the final handshake.
    logic [7:0] mem [0:MaxBytes-1];
    logic [7:0] data_q;
    wire push = octet_done && idle_snapshot && count >= 3 && count < MaxBytes+3;
    wire pop = rx_valid && rx_ready;
    wire store = tx_valid && tx_ready;
    wire [12:0] payload_pos = count - 13'd3;
    wire [12:0] next_read = phase == Send ? index + {12'b0,pop} :
                            phase == Full ? payload_pos : 0;
    always_ff @(posedge clk) begin
        if (push) mem[payload_pos] <= octet;
        else if (store) mem[index] <= tx_data;
        else if (next_read < MaxBytes) data_q <= mem[next_read];
    end
    assign rx_valid = live && phase == Send;
    assign rx_last = rx_valid && index + 1'b1 == length;
    assign rx_kind = rx_valid ? kind : 0;
    assign rx_length = rx_valid ? length : 0;
    assign rx_data = rx_valid ? data_q : 0;
    assign tx_ready = live && phase == Receive && !reject;

    always_ff @(posedge clk) begin
        if (!live) begin
            phase <= Empty;
            index <= 0;
            length <= 0;
            kind <= 0;
            malformed <= 0;
        end else case (phase)
            Empty: if (finish && idle_snapshot) begin
                if (submit) begin
                    kind <= opcode;
                    length <= declared[12:0];
                    phase <= Prefetch;
                    malformed <= 0;
                end else if (!(exact && opcode == Poll && count == 3))
                    malformed <= 1;
            end
            Prefetch: phase <= Send;
            Send: if (pop) begin
                if (rx_last) begin
                    index <= 0;
                    phase <= Receive;
                end else index <= index + 1'b1;
            end
            Receive: if (reject || (store && !tx_last && index == MaxBytes-1)) begin
                phase <= Error;
                index <= 0;
            end else if (store) begin
                if (tx_last) begin
                    length <= index + 1'b1;
                    index <= 0;
                    phase <= Full;
                end else index <= index + 1'b1;
            end
            Full, Error: if (finish && consume) phase <= Empty;
            default: phase <= Error;
        endcase
    end

    // Snapshot once per selection. Never switch from busy to reply mid-poll.
    wire [7:0] out_byte = count == 0 ? status :
                          count == 1 ? {3'b0,reply_size[12:8]} :
                          count == 2 ? reply_size[7:0] :
                          opcode == Fetch && status == Reply && payload_pos < reply_size ?
                          data_q : 0;
    assign miso_oe = live && !cs_n && active;
    assign miso = miso_oe && out_bit;
    always_ff @(posedge clk) begin
        if (!live) begin
            armed <= 0;
            active <= 0;
            out_bit <= 0;
        end else if (!selected) begin
            armed <= &settled;
            active <= 0;
            out_bit <= 0;
        end else if (cs_q && armed) begin
            active <= 1;
            armed <= 0;
            polarity <= sync[1];
            count <= 0;
            bits <= 0;
            bad <= 0;
            opcode <= 0;
            declared <= 0;
            shift <= 0;
            out_bit <= 0;
            status <= phase == Empty ? (malformed ? Malformed : Ready) :
                      phase == Full ? Reply : phase == Error ? Rejected : Busy;
            reply_size <= phase == Full ? length : 0;
        end else if (active) begin
            if (fall) out_bit <= out_byte[7-bits];
            if (rise) begin
                shift <= {shift[5:0],sync[0]};
                bits <= bits + 1'b1;
                if (bits == 7) begin
                    if (count < MaxBytes+3) count <= count + 1'b1;
                    else bad <= 1;
                    if (count == 0) opcode <= octet;
                    else begin
                        if (count == 1) declared[15:8] <= octet;
                        if (count == 2) declared[7:0] <= octet;
                        if ((opcode == Fetch || opcode == Poll) && octet != 0) bad <= 1;
                    end
                end
            end
        end
    end
endmodule
`default_nettype wire
