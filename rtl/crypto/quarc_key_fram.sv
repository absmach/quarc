// SPDX-License-Identifier: CERN-OHL-P-2.0
// Dedicated FM25V02A mode-0 SPI port. The memory domain finishes any
// accepted transfer independently of a client abort or warm reboot.
`timescale 1ns/1ps
`default_nettype none
module quarc_key_fram #(
    // The device needs 250 us after power-up. 14 bits give 328 us at 50 MHz.
    parameter integer StartupBits = 14
) (
    input wire clk, por_n, req, write, bank,
    input wire [8:0] index,
    input wire [127:0] wdata,
    output wire idle, done, fault,
    output wire [127:0] rdata,
    output wire cs_n, sck, mosi,
    input wire miso
);
    typedef enum logic [3:0] {Delay, Disable, CheckOff, Idle, Enable, CheckOn,
                              Write, CheckWrite, Read, Reply, Failed} phase_t;
    phase_t phase;
    logic [StartupBits-1:0] delay_count;
    // FM25V02A needs 60 ns deselected at low supply. Hold four clocks, 80 ns at 50 MHz.
    logic [1:0] rest;
    logic [15:0] address;
    logic [127:0] payload, rx;
    logic [151:0] tx;
    logic [7:0] left;
    logic active, high, finish, writing;
    assign cs_n = !por_n || !active;
    assign sck = !cs_n && high;
    assign mosi = !cs_n && tx[151];
    assign idle = por_n && phase == Idle;
    assign done = por_n && phase == Reply;
    assign fault = por_n && phase == Failed;
    assign rdata = done && !writing ? rx : 0;
    always_ff @(posedge clk) begin
        if (!por_n || active) rest <= 3; else if (rest != 0) rest <= rest - 1'b1;
        if (!por_n) begin
            phase <= Delay;
            delay_count <= 0;
            active <= 0;
            high <= 0;
            finish <= 0;
            writing <= 0;
            address <= 0;
            payload <= 0;
            tx <= 0;
            rx <= 0;
            left <= 0;
        end else if (active) begin
            if (left == 0) begin
                active <= 0;
                finish <= 1;
            end else begin
                high <= !high;
                if (!high) rx <= {rx[126:0],miso};
                else begin
                    tx <= {tx[150:0],1'b0};
                    left <= left - 1'b1;
                end
            end
        end else if (finish) begin
            finish <= 0;
            case (phase)
                Disable: phase <= CheckOff;
                CheckOff: if (rx[7:0] == 0) phase <= Idle; else phase <= Failed;
                Enable: phase <= CheckOn;
                CheckOn: if (rx[7:0] == 2) phase <= Write; else phase <= Failed;
                Write: phase <= CheckWrite;
                CheckWrite: if (rx[7:0] == 0) phase <= Reply; else phase <= Failed;
                Read: phase <= Reply;
                default: phase <= Failed;
            endcase
        end else if (phase == Delay) begin
            if (&delay_count) phase <= Disable;
            else delay_count <= delay_count + 1'b1;
        end else if (phase == Idle) begin
            if (req) begin
                // 0x2000 and 0x4000. The policy page is never selected.
                address <= {1'b0,bank,!bank,index,4'b0};
                writing <= write;
                payload <= wdata;
                if (index > 272) phase <= Failed;
                else if (write) phase <= Enable;
                else phase <= Read;
            end
        end else if (phase == Reply) phase <= Idle;
        else if (phase != Failed && rest == 0) begin
            active <= 1;
            case (phase)
                Disable: begin tx <= {8'h04,144'b0}; left <= 8; end
                Enable: begin tx <= {8'h06,144'b0}; left <= 8; end
                CheckOff, CheckOn, CheckWrite: begin tx <= {8'h05,144'b0}; left <= 16; end
                Write: begin tx <= {8'h02,address,payload}; left <= 152; end
                Read: begin tx <= {8'h03,address,128'b0}; left <= 152; end
                default: begin active <= 0; phase <= Failed; end
            endcase
        end
    end
endmodule
`default_nettype wire
