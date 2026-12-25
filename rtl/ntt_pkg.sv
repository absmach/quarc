// ntt_pkg.sv - types and modular helpers for the ML-KEM NTT (q = 3329)

package ntt_pkg;

  localparam int unsigned CoeffW = 12;
  typedef logic [CoeffW-1:0] coeff_t;

  localparam logic [12:0] Q = 13'd3329;

  typedef enum logic [2:0] {
    OpNone = 3'd0,
    OpFwd  = 3'd1,   // forward NTT of polynomial A
    OpInv  = 3'd2,   // inverse NTT of polynomial A, including the 1/128 scaling
    OpMul  = 3'd3,   // A <- A * B in the NTT domain (basemul)
    OpWipe = 3'd4    // clear all coefficients and data registers
  } ntt_op_e;

  // All helpers take and return fully reduced values (0 .. q-1).
  function automatic coeff_t add_q(coeff_t x, coeff_t y);
    logic [12:0] s;
    s = {1'b0, x} + {1'b0, y};
    if (s >= Q) s = s - Q;
    return s[11:0];
  endfunction

  function automatic coeff_t sub_q(coeff_t x, coeff_t y);
    logic [12:0] s;
    s = {1'b0, x} - {1'b0, y};
    if (s[12]) s = s + Q;
    return s[11:0];
  endfunction

  // x / 2 mod q
  function automatic coeff_t half_q(coeff_t x);
    logic [12:0] s;
    s = x[0] ? ({1'b0, x} + Q) : {1'b0, x};
    return s[12:1];
  endfunction

endpackage
