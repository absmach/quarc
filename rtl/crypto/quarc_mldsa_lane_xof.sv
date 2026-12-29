// SPDX-License-Identifier: CERN-OHL-P-2.0
// SHAKE for the managed signing profile. The 25 lanes circulate through
// one 64-bit datapath. Clear overwrites all data registers on one edge.
`timescale 1ns/1ps
`default_nettype none
module quarc_mldsa_lane_xof (
    input wire clk, rst_n, clear, shake128, absorb, finish, take,
    input wire [7:0] octet,
    output wire ready, valid,
    output wire [7:0] out
);
    typedef enum logic [2:0] {InputBytes, Pad, OutputBytes, Capacity,
                              Parity, Theta, RhoPi, Chi} phase_t;
    phase_t phase;
    logic [1599:0] sponge;
    logic [319:0] columns;
    logic [127:0] row_start;
    logic [55:0] partial;
    logic [4:0] lane, round_idx;
    logic [2:0] offset, x;
    logic wide, squeezing;
    wire last = lane == (wide ? 20 : 16) && &offset;
    wire [7:0] incoming = phase == Pad ? (last ? 8'h80 : 0) :
                          finish ? (last ? 8'h9f : 8'h1f) : octet;
    assign ready = phase == InputBytes;
    assign valid = phase == OutputBytes;
    assign out = valid ? sponge[8*offset+:8] : 0;

    // FIPS 202 rotation offsets in reverse lane order, lane = x + 5*y.
    localparam logic [149:0] Rho = {
        6'd14,6'd56,6'd61,6'd2,6'd18,
        6'd8,6'd21,6'd15,6'd45,6'd41,
        6'd39,6'd25,6'd43,6'd10,6'd3,
        6'd20,6'd55,6'd6,6'd44,6'd36,
        6'd27,6'd28,6'd62,6'd1,6'd0};
    wire [1599:0] moved;
    for (genvar i=0;i<25;i++) begin : rho_pi
        localparam integer Dest = i/5 + 5*((2*(i%5) + 3*(i/5))%5);
        localparam integer Rot = int'(Rho[6*i+:6]);
        wire [63:0] v = sponge[64*i+:64];
        assign moved[64*Dest+:64] = (v << Rot) | (v >> (64-Rot));
    end

    function [63:0] rc_iota;
        input [4:0] rnd;
        begin
            case (rnd)
                5'd0:  rc_iota = 64'h0000000000000001;
                5'd1:  rc_iota = 64'h0000000000008082;
                5'd2:  rc_iota = 64'h800000000000808A;
                5'd3:  rc_iota = 64'h8000000080008000;
                5'd4:  rc_iota = 64'h000000000000808B;
                5'd5:  rc_iota = 64'h0000000080000001;
                5'd6:  rc_iota = 64'h8000000080008081;
                5'd7:  rc_iota = 64'h8000000000008009;
                5'd8:  rc_iota = 64'h000000000000008A;
                5'd9:  rc_iota = 64'h0000000000000088;
                5'd10: rc_iota = 64'h0000000080008009;
                5'd11: rc_iota = 64'h000000008000000A;
                5'd12: rc_iota = 64'h000000008000808B;
                5'd13: rc_iota = 64'h800000000000008B;
                5'd14: rc_iota = 64'h8000000000008089;
                5'd15: rc_iota = 64'h8000000000008003;
                5'd16: rc_iota = 64'h8000000000008002;
                5'd17: rc_iota = 64'h8000000000000080;
                5'd18: rc_iota = 64'h000000000000800A;
                5'd19: rc_iota = 64'h800000008000000A;
                5'd20: rc_iota = 64'h8000000080008081;
                5'd21: rc_iota = 64'h8000000000008080;
                5'd22: rc_iota = 64'h0000000080000001;
                5'd23: rc_iota = 64'h8000000080008008;
                default: rc_iota = 64'h0;
            endcase
        end
    endfunction

    wire [63:0] head = sponge[63:0];
    // After 25 parity clocks columns[63:0] holds C[0]. Rotate the
    // five accumulators with the lanes to avoid a column selector.
    wire [63:0] delta = columns[319:256] ^ {columns[126:64],columns[127]};
    // Chi must read the original first two lanes across each row wrap.
    wire [63:0] b = x == 4 ? row_start[63:0] : sponge[127:64];
    wire [63:0] c = x == 4 ? row_start[127:64] :
                    x == 3 ? row_start[63:0] : sponge[191:128];
    wire [63:0] chi_lane = head ^ (~b & c) ^ (lane == 0 ? rc_iota(round_idx) : 0);
    wire input_step = (ready && (absorb || finish)) || phase == Pad;
    wire byte_step = input_step || (valid && take);
    wire rotate = (byte_step && &offset) || phase == Capacity ||
                  phase == Parity || phase == Theta || phase == Chi;
    wire [63:0] tail = phase == Theta ? head ^ delta :
                       phase == Chi ? chi_lane :
                       input_step ? head ^ {incoming,partial} : head;

    always_ff @(posedge clk) begin
        if (!rst_n || clear) begin
            sponge <= 0;
            columns <= 0;
            row_start <= 0;
            partial <= 0;
            lane <= 0;
            round_idx <= 0;
            offset <= 0;
            x <= 0;
            phase <= InputBytes;
            wide <= shake128;
            squeezing <= 0;
        end else begin
            if (phase == RhoPi) sponge <= moved;
            else if (rotate) sponge <= {tail,sponge[1599:64]};
            if (rotate) lane <= lane == 24 ? 0 : lane + 1'b1;
            case (phase)
                InputBytes, Pad, OutputBytes: if (byte_step) begin
                    offset <= offset + 1'b1;
                    if (input_step) partial <= &offset ? 0 : {incoming,partial[55:8]};
                    if (ready && finish) squeezing <= 1;
                    if (last) phase <= Capacity;
                    else if (ready && finish) phase <= Pad;
                end
                Capacity: if (lane == 24) phase <= Parity;
                Parity: begin
                    columns <= {columns[63:0] ^ head,columns[319:64]};
                    if (lane == 24) phase <= Theta;
                end
                Theta: begin
                    columns <= {columns[63:0],columns[319:64]};
                    if (lane == 24) phase <= RhoPi;
                end
                RhoPi: begin
                    columns <= 0;
                    phase <= Chi;
                end
                Chi: begin
                    if (x == 0) row_start <= sponge[127:0];
                    x <= x == 4 ? 0 : x + 1'b1;
                    if (lane == 24) begin
                        row_start <= 0;
                        if (round_idx == 23) begin
                            round_idx <= 0;
                            if (squeezing) phase <= OutputBytes;
                            else phase <= InputBytes;
                        end else begin
                            round_idx <= round_idx + 1'b1;
                            phase <= Parity;
                        end
                    end
                end
                default: phase <= InputBytes;
            endcase
        end
    end
endmodule
`default_nettype wire
