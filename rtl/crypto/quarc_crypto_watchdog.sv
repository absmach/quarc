// SPDX-License-Identifier: CERN-OHL-P-2.0
// Independent of processor reset. A grant must start with grant_i low.
`default_nettype none
`timescale 1ns/1ps
module quarc_crypto_watchdog #(
    parameter int CounterBits = 21
) (
    input wire clk_i, grant_i, pending_i,
    output logic timeout_o, restart_o
);
    logic [CounterBits-1:0] elapsed;
    always_ff @(posedge clk_i) begin
        restart_o <= 0;
        if (!grant_i) begin
            elapsed <= 0;
            timeout_o <= 0;
        end else if (!pending_i || timeout_o) begin
            elapsed <= 0;
        end else if (&elapsed) begin
            elapsed <= 0;
            timeout_o <= 1;
            restart_o <= 1;
        end else elapsed <= elapsed + 1'b1;
    end

`ifdef FORMAL
    logic past_valid = 0;
    always @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!grant_i);
        if (past_valid) begin
            if (timeout_o) assert(elapsed == 0);
            assert(restart_o == (timeout_o && !$past(timeout_o)));
            if (!$past(grant_i)) assert(!timeout_o && elapsed == 0);
            else if ($past(timeout_o)) assert(timeout_o && !restart_o);
            else if (!$past(pending_i)) assert(!timeout_o && elapsed == 0);
            else if ($past(&elapsed)) assert(timeout_o && restart_o);
            else assert(!timeout_o && elapsed == $past(elapsed) + 1'b1);
            cover(restart_o);
            cover(!timeout_o && $past(timeout_o && !grant_i));
        end
    end
`endif
endmodule
`default_nettype wire
