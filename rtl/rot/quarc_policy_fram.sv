// SPDX-License-Identifier: CERN-OHL-P-2.0
// FM25V02A reference backend. Private mode-0 SPI at clk_i/2.
// por_ni belongs to the memory power domain, independent of client resets.
`timescale 1ns/1ps
`default_nettype none
module quarc_policy_fram (
    input wire clk_i, por_ni,
    input wire start_i, program_i,
    input wire [2:0] index_i,
    input wire [41:0] code_i,
    output wire quiet_o, complete_o, fault_o,
    output wire [41:0] code_o,
    output wire cs_no, sck_o, mosi_o,
    input wire miso_i
);
    localparam logic [41:0] SelectA = 42'h22e00000002, SelectB = 42'h21e00000001;
    localparam logic [7:0] TokenA = 8'ha5, TokenB = 8'h5a;
    typedef enum logic [3:0] {Disable, CheckOff, Idle, Enable, CheckOn,
                              Write, CheckWrite, Read, Reply, Failed} phase_t;
    phase_t phase;
    logic [2:0] index;
    logic writing, active, high, finish;
    // FM25V02A needs 60 ns deselected at low supply. Hold four clocks, 80 ns at 50 MHz.
    logic [1:0] rest;
    logic [6:0] left;
    logic [71:0] tx;
    logic [47:0] rx, expected;
    wire selector = index == 6;
    wire [15:0] address = {10'b0,index,3'b0};
    wire [7:0] token = rx[7:0];
    wire valid_read = selector ? (token == TokenA || token == TokenB || token == 8'hff)
                               : &rx[47:42];
    wire readback_ok = selector ? token == expected[47:40] : rx == expected;
    wire legal = index_i < 7 && (!program_i || index_i != 6 ||
                                  code_i == SelectA || code_i == SelectB);

    assign cs_no = !por_ni || !active;
    assign sck_o = !cs_no && high;
    assign mosi_o = !cs_no && tx[71];
    assign quiet_o = por_ni && phase == Idle;
    assign complete_o = por_ni && phase == Reply;
    assign fault_o = por_ni && phase == Failed;
    assign code_o = !complete_o || writing ? 0 : !selector ? rx[41:0] :
                    token == TokenA ? SelectA : token == TokenB ? SelectB : '1;

    always_ff @(posedge clk_i) begin
        if (!por_ni || active) rest <= 3; else if (rest != 0) rest <= rest - 1'b1;
        if (!por_ni) begin
            phase <= Disable;
            active <= 0;
            high <= 0;
            finish <= 0;
            left <= 0;
            tx <= 0;
            rx <= 0;
            expected <= 0;
            index <= 0;
            writing <= 0;
        end else if (start_i && (!quiet_o || !legal)) begin
            active <= 0;
            high <= 0;
            finish <= 0;
            phase <= Failed;
        end else if (active) begin
            // Leave CS low for one full clock after the last falling edge.
            if (left == 0) begin
                active <= 0;
                finish <= 1;
            end else begin
                high <= !high;
                if (!high) rx <= {rx[46:0],miso_i};
                else begin
                    tx <= {tx[70:0],1'b0};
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
                CheckWrite: if (rx[7:0] == 0) phase <= Read; else phase <= Failed;
                Read: if (valid_read && (!writing || readback_ok)) phase <= Reply;
                      else phase <= Failed;
                default: phase <= Failed;
            endcase
        end else if (phase == Idle) begin
            if (start_i) begin
                index <= index_i;
                writing <= program_i;
                expected <= index_i == 6 ? {code_i == SelectA ? TokenA : TokenB,40'b0}
                                         : {6'h3f,code_i};
                if (program_i) phase <= Enable; else phase <= Read;
            end
        end else if (phase == Reply) phase <= Idle;
        else if (phase != Failed && rest == 0) begin
            active <= 1;
            case (phase)
                Disable, Enable: begin
                    tx <= {phase == Disable ? 8'h04 : 8'h06,64'b0};
                    left <= 8;
                end
                CheckOff, CheckOn, CheckWrite: begin
                    tx <= {8'h05,64'b0};
                    left <= 16;
                end
                Write, Read: begin
                    tx <= {phase == Write ? 8'h02 : 8'h03,address,
                           phase == Write ? expected : 48'b0};
                    left <= selector ? 32 : 72;
                end
                default: begin
                    active <= 0;
                    phase <= Failed;
                end
            endcase
        end
    end
`ifdef FORMAL
    logic past_valid = 0;
    logic [2:0] deselected = 0;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!cs_no) deselected <= 0;
        else if (deselected != 4) deselected <= deselected + 1'b1;
        if (past_valid && $past(cs_no) && !cs_no) assert(deselected == 4);
        if (!past_valid) assume(!por_ni);
        if (past_valid) begin
            if (!por_ni) assert(cs_no && !sck_o && !mosi_o && !quiet_o && !complete_o && !fault_o);
            if (quiet_o || complete_o || fault_o) assert(cs_no && !sck_o);
            if (cs_no) assert(!sck_o && !mosi_o);
            if ($past(!por_ni)) assert(phase == Disable && !active && !finish);
            if ($past(por_ni && start_i && (phase != Idle || index_i == 7 ||
                      (program_i && index_i == 6 && code_i != SelectA && code_i != SelectB))) && por_ni)
                assert(fault_o && cs_no);
            if ($past(por_ni && fault_o) && por_ni) assert(fault_o);
            if (phase == Write && $past(phase) != Write)
                assert(writing && $past(phase == CheckOn && rx[7:0] == 2));
            if (phase == Read && $past(phase) != Read)
                assert($past(writing ? phase == CheckWrite && rx[7:0] == 0 : phase == Idle) || !writing);
            if (phase == Idle && ($past(phase) == CheckOff)) assert($past(rx[7:0]) == 0);
            // A write completes only on a full, matching readback.
            if (complete_o && writing)
                assert($past(phase == Read) && (selector ? rx[7:0] == expected[47:40] : rx == expected));
            if (!complete_o || writing) assert(code_o == 0);
            cover(phase == Idle);
        end
    end
`endif
endmodule
`default_nettype wire
