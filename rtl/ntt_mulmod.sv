// ntt_mulmod.sv - pipelined a * b mod 3329 (Barrett), one result per cycle
//
// Operands presented in cycle t give r_o in cycle t + 4.

module ntt_mulmod
  import ntt_pkg::*;
(
  input  logic   clk_i,
  input  coeff_t a_i,
  input  coeff_t b_i,
  output coeff_t r_o
);

  localparam logic [12:0] BarrettM = 13'd5039;   // floor(2^24 / q)

  coeff_t      a_q, b_q, r_d;
  logic [23:0] prod_q, prod2_q;
  logic [36:0] est;
  logic [12:0] quot_q;
  logic [12:0] rem;

  assign est = prod_q * BarrettM;

  // The estimate is low by at most 1, so the remainder is below 2q and 13 bits
  // of the subtraction are enough.
  assign rem = prod2_q[12:0] - 13'(quot_q * Q);
  assign r_d = (rem >= Q) ? 12'(rem - Q) : rem[11:0];

  always_ff @(posedge clk_i) begin
    a_q     <= a_i;
    b_q     <= b_i;
    prod_q  <= a_q * b_q;
    prod2_q <= prod_q;
    quot_q  <= est[36:24];
    r_o     <= r_d;
  end

endmodule
