// tb_ntt_rand.sv - ntt_core against corner-case and random polynomials
//
// Runs every case in kat/ntt_rand.txt back to back, so stale state from one
// operation would corrupt the next. Also checks that B is preserved and that
// the cycle count depends only on the operation (constant time).

`timescale 1ns/1ps

module tb_ntt_rand;
  import ntt_pkg::*;

  localparam int NumCases = 48;
  localparam int Stride   = 1 + 3 * 256;

  logic       clk = 1'b0;
  logic       rst_n = 1'b0;
  logic       start = 1'b0;
  ntt_op_e    op = OpNone;
  logic       busy, done;
  logic       req = 1'b0;
  logic       we = 1'b0;
  logic [8:0] addr = '0;
  coeff_t     wdata = '0;
  coeff_t     rdata;

  always #5 clk = ~clk;

  ntt_core dut (
    .clk_i(clk), .rst_ni(rst_n), .start_i(start), .op_i(op), .busy_o(busy), .done_o(done),
    .host_req_i(req), .host_we_i(we), .host_addr_i(addr), .host_wdata_i(wdata),
    .host_rdata_o(rdata)
  );

  logic [11:0] vec [0:NumCases*Stride-1];
  int cycles, base, failures, mism;
  int op_cycles [4];

  initial begin
    $readmemh("kat/ntt_rand.txt", vec);
    failures = 0;
    for (int i = 0; i < 4; i++) op_cycles[i] = 0;
    repeat (3) @(negedge clk);
    rst_n = 1'b1;

    for (int c = 0; c < NumCases; c++) begin
      base = c * Stride;
      for (int i = 0; i < 512; i++) begin
        @(negedge clk);
        req = 1'b1; we = 1'b1; addr = 9'(i); wdata = vec[base + 1 + i];
      end
      @(negedge clk);
      req = 1'b0; we = 1'b0;
      op = ntt_op_e'(vec[base][2:0]); start = 1'b1;
      @(negedge clk);
      start = 1'b0;
      // host accesses while busy must have no effect
      req = 1'b1; we = 1'b1; addr = 9'd5; wdata = 12'hABC;
      cycles = 0;
      while (!done && cycles < 5000) begin
        @(negedge clk);
        cycles++;
        if (cycles == 100) req = 1'b0;
      end
      req = 1'b0; we = 1'b0;
      if (op_cycles[op[1:0]] == 0) op_cycles[op[1:0]] = cycles;
      else if (op_cycles[op[1:0]] != cycles) begin
        $display("FAIL: case %0d op %0d took %0d cycles, not %0d", c, op, cycles, op_cycles[op[1:0]]);
        failures++;
      end

      mism = 0;
      for (int i = 0; i < 512; i++) begin
        @(negedge clk);
        req = 1'b1; addr = 9'(i);
        @(negedge clk);
        req = 1'b0;
        // 0..255: result; 256..511: B unchanged
        if (rdata !== vec[base + 1 + ((i < 256) ? 512 + i : i)]) mism++;
      end
      if (mism != 0) begin
        $display("FAIL: case %0d op %0d: %0d words differ", c, op, mism);
        failures++;
      end
    end

    if (failures == 0)
      $display("PASS: %0d cases; cycles fwd=%0d inv=%0d mul=%0d",
               NumCases, op_cycles[1], op_cycles[2], op_cycles[3]);
    else
      $display("FAIL: %0d failures", failures);
    $finish;
  end

endmodule
