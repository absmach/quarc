// SPDX-License-Identifier: CERN-OHL-P-2.0
// Byte interface to the existing public Keccak permutation. A separate
// finish handshake supports empty messages and exact rate multiples.
`timescale 1ns/1ps
`default_nettype none
module quarc_mldsa_xof (
    input wire clk, rst_n, clear, shake128, absorb, finish, take,
    input wire [7:0] octet,
    output wire ready, valid,
    output wire [7:0] out
);
    typedef enum logic [2:0] {InputBytes, Pad, Launch, WaitRound, OutputBytes} phase_t;
    phase_t phase;
    logic [1599:0] sponge;
    logic [7:0] pos;
    logic wide, squeezing;
    wire last = pos == (wide ? 167 : 135);
    wire [1599:0] permuted;
    wire done;
    wire [7:0] incoming = phase == Pad ? (last ? 8'h80 : 0) :
                          finish ? (last ? 8'h9f : 8'h1f) : octet;
    wire [7:0] mixed = sponge[7:0] ^ incoming;
    assign ready = phase == InputBytes;
    assign valid = phase == OutputBytes;
    assign out = sponge[7:0];
    keccak_f1600 permutation (.clk, .rst_n(rst_n && !clear), .start(phase == Launch),
        .state_in(sponge), .state_out(permuted), .done);
    always_ff @(posedge clk) begin
        if (!rst_n || clear) begin
            sponge <= 0;
            phase <= InputBytes;
            pos <= 0;
            wide <= shake128;
            squeezing <= 0;
        end else case (phase)
            InputBytes, Pad: if (absorb || finish || phase == Pad) begin
                if (wide) sponge[1343:0] <= {mixed,sponge[1343:8]};
                else sponge[1087:0] <= {mixed,sponge[1087:8]};
                if (finish) squeezing <= 1;
                if (last) phase <= Launch;
                else if (finish) phase <= Pad;
                pos <= pos+1'b1;
            end
            Launch: phase <= WaitRound;
            WaitRound: if (done) begin
                sponge <= permuted;
                pos <= 0;
                if (squeezing) phase <= OutputBytes;
                else phase <= InputBytes;
            end
            OutputBytes: if (take) begin
                if (wide) sponge[1343:0] <= {sponge[7:0],sponge[1343:8]};
                else sponge[1087:0] <= {sponge[7:0],sponge[1087:8]};
                if (last) phase <= Launch;
                pos <= pos+1'b1;
            end
            default: phase <= InputBytes;
        endcase
    end
endmodule
`default_nettype wire
