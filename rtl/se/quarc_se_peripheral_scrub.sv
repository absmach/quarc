// SPDX-License-Identifier: CERN-OHL-P-2.0
// Reuse the CPU peripherals' existing ports while Ibex is held in reset.
`timescale 1ns/1ps
`default_nettype none
module quarc_se_peripheral_scrub (
    input wire clk, por_n, hold,
    output wire clean, fault,
    output wire sha_we,
    output wire [5:0] sha_addr,
    input wire sha_bad,
    output logic ntt_enable,
    output wire ntt_req, ntt_we,
    input wire ntt_ack, ntt_done,
    input wire [31:0] ntt_rdata
);
    typedef enum logic [2:0] {Reset, Clear, Verify, WaitNtt, Read, Check, Done, Failed} state_t;
    state_t state;
    logic [8:0] index_q;

    assign clean = hold && state == Done;
    assign fault = state == Failed;
    assign sha_we = hold && state == Clear;
    assign sha_addr = index_q[5:0];
    assign ntt_we = sha_we && index_q == 0;
    assign ntt_req = ntt_we || (hold && state == Read);

    // Launch OpWipe alongside the first SHA write. The alert controller
    // bounds the whole transaction, including a missing completion.
    always_ff @(posedge clk or negedge por_n) begin
        if (!por_n) begin
            ntt_enable <= 0;
            state <= Reset;
            index_q <= 0;
        end else if (fault || (ntt_req && !ntt_ack)) begin
            ntt_enable <= 0;
            state <= Failed;
        end else if (!hold) begin
            ntt_enable <= 0;
            state <= Reset;
            index_q <= 0;
        end else case (state)
            Reset: begin
                // Register the release of the NTT asynchronous reset.
                ntt_enable <= 1;
                state <= Clear;
            end
            Clear, Verify: begin
                if (state == Verify && sha_bad) begin
                    ntt_enable <= 0;
                    state <= Failed;
                end else if (index_q == 63) begin
                    if (state == Clear) state <= Verify;
                    else state <= WaitNtt;
                    index_q <= 0;
                end else index_q <= index_q + 1'b1;
            end
            WaitNtt: if (ntt_done) state <= Read;
            // The NTT read pointer advances on the response edge.
            Read: state <= Check;
            Check: begin
                if (!ntt_done || |ntt_rdata || &index_q) ntt_enable <= 0;
                if (!ntt_done || |ntt_rdata) state <= Failed;
                else if (&index_q) state <= Done;
                else begin
                    index_q <= index_q + 1'b1;
                    state <= Read;
                end
            end
            Done: state <= Done;
            default: state <= Failed;
        endcase
    end
endmodule
`default_nettype wire
