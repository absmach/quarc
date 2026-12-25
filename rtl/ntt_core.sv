// ntt_core.sv - ML-KEM (FIPS 203) NTT / inverse NTT / basemul
//
// Memory: 512 coefficients, A at 0..255 and B at 256..511, in two 1R1W banks.
// The bank is the parity of the address, so the two operands of any butterfly
// (addresses differing in one bit) and of any basemul pair are always in
// different banks and can be read, or written, in one cycle.
//
// One modular multiplier is shared by all operations. Timing depends only on
// the operation, never on the data:
//   forward / inverse : 7 layers * (128 butterflies + 6 drain) = 938 cycles
//   basemul           : 128 pairs * 5 products + 7 drain       = 647 cycles
//   wipe              : 256 rows                               = 256 cycles
//
// Masking: every operation is linear in A, and in B. A secret split into two
// random shares is processed one share at a time, with a wipe in between so
// that no register or memory word goes from one share to the other.
//
// The host may access the memory only while busy_o is low; host accesses are
// ignored otherwise. host_rdata_o is valid the cycle after a read and holds.

module ntt_core
  import ntt_pkg::*;
(
  input  logic       clk_i,
  input  logic       rst_ni,

  input  logic       start_i,
  input  ntt_op_e    op_i,
  output logic       busy_o,
  output logic       done_o,         // one-cycle pulse

  input  logic       host_req_i,
  input  logic       host_we_i,
  input  logic [8:0] host_addr_i,
  input  coeff_t     host_wdata_i,
  output coeff_t     host_rdata_o
);

  `include "ntt_zetas.vh"

  // Cycles from issuing the last read to the first cycle after its write.
  localparam logic [2:0] BflyDrain = 3'd6;
  localparam logic [2:0] MulDrain  = 3'd7;
  localparam int unsigned MulLat   = 4;

  typedef enum logic [2:0] {StIdle, StBfly, StBflyDrain, StMul, StMulDrain, StWipe} state_e;

  // What a multiplier slot computes. Mul11 is not collected from the pipeline:
  // its result is consumed directly as the operand of MulZ.
  typedef enum logic [2:0] {
    SlotNone, SlotBfly, Slot11, Slot00, Slot01, Slot10, SlotZ
  } slot_e;

  typedef struct packed {
    slot_e      slot;
    logic [8:0] addr_a;
    logic [8:0] addr_b;
    coeff_t     side;       // butterfly value that bypasses the multiplier
    logic       neg;        // basemul: odd pairs use -zeta
  } pipe_t;

  // ------------------------------------------------------------------
  // Sequencer
  // ------------------------------------------------------------------
  state_e     state_q, state_d;
  ntt_op_e    op_q, op_d;
  logic [2:0] layer_q, layer_d;
  logic [6:0] cnt_q, cnt_d;          // butterfly in layer, or basemul pair
  logic [6:0] prev_q, prev_d;        // previous basemul pair
  logic [2:0] phase_q, phase_d;      // basemul slot 0..4, or drain counter
  logic       done_d;

  always_comb begin
    state_d = state_q;
    op_d    = op_q;
    layer_d = layer_q;
    cnt_d   = cnt_q;
    prev_d  = prev_q;
    phase_d = phase_q;
    done_d  = 1'b0;

    unique case (state_q)
      StIdle: begin
        if (start_i) begin
          op_d    = op_i;
          layer_d = '0;
          cnt_d   = '0;
          phase_d = '0;
          unique case (op_i)
            OpFwd, OpInv: state_d = StBfly;
            OpMul:        state_d = StMul;
            OpWipe:       state_d = StWipe;
            default:      done_d  = 1'b1;     // nothing to do
          endcase
        end
      end

      StBfly: begin
        cnt_d = cnt_q + 7'd1;
        if (cnt_q == 7'd127) begin
          phase_d = 3'd1;
          state_d = StBflyDrain;
        end
      end

      StBflyDrain: begin
        phase_d = phase_q + 3'd1;
        if (phase_q == BflyDrain) begin
          phase_d = '0;
          layer_d = layer_q + 3'd1;
          state_d = StBfly;
          if (layer_q == 3'd6) begin
            state_d = StIdle;
            done_d  = 1'b1;
          end
        end
      end

      StMul: begin
        phase_d = phase_q + 3'd1;
        if (phase_q == 3'd4) begin
          phase_d = '0;
          prev_d  = cnt_q;
          cnt_d   = cnt_q + 7'd1;
          if (cnt_q == 7'd127) state_d = StMulDrain;
        end
      end

      StMulDrain: begin
        phase_d = phase_q + 3'd1;
        if (phase_q == MulDrain - 3'd1) begin
          state_d = StIdle;
          done_d  = 1'b1;
        end
      end

      StWipe: begin                           // row {layer_q[0], cnt_q}
        cnt_d = cnt_q + 7'd1;
        if (cnt_q == 7'd127) begin
          layer_d = 3'd1;
          if (layer_q[0]) begin
            state_d = StIdle;
            done_d  = 1'b1;
          end
        end
      end

      default: state_d = StIdle;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= StIdle;
      op_q    <= OpNone;
      layer_q <= '0;
      cnt_q   <= '0;
      prev_q  <= '0;
      phase_q <= '0;
      done_o  <= 1'b0;
    end else begin
      state_q <= state_d;
      op_q    <= op_d;
      layer_q <= layer_d;
      cnt_q   <= cnt_d;
      prev_q  <= prev_d;
      phase_q <= phase_d;
      done_o  <= done_d;
    end
  end

  logic wipe;
  assign busy_o = (state_q != StIdle);
  assign wipe   = (state_q == StWipe);

  // ------------------------------------------------------------------
  // Butterfly addresses and twiddle index
  // ------------------------------------------------------------------
  // Operands differ in bit `span`: 7..1 for forward layers, 1..7 for inverse.
  logic [2:0] span;
  logic [7:0] low_mask, block, bfly_a, bfly_b;
  logic [6:0] zeta_idx;

  assign span     = (op_q == OpInv) ? (layer_q + 3'd1) : (3'd7 - layer_q);
  assign low_mask = (8'd1 << span) - 8'd1;
  assign block    = {1'b0, cnt_q} >> span;
  assign bfly_a   = (({1'b0, cnt_q} & ~low_mask) << 1) | ({1'b0, cnt_q} & low_mask);
  assign bfly_b   = bfly_a | (8'd1 << span);

  always_comb begin
    unique case (op_q)
      OpFwd:   zeta_idx = 7'((8'd1   << layer_q) + block);
      OpInv:   zeta_idx = 7'((8'd128 >> layer_q) - 8'd1 - block);
      default: zeta_idx = {1'b1, prev_q[6:1]};
    endcase
  end

  coeff_t zeta_q;
  always_ff @(posedge clk_i) zeta_q <= zget(zeta_idx);

  // ------------------------------------------------------------------
  // Memory
  // ------------------------------------------------------------------
  function automatic logic bank_of(logic [8:0] addr);
    return ^addr[7:0];
  endfunction

  function automatic logic [7:0] row_of(logic [8:0] addr);
    return {addr[8], addr[7:1]};
  endfunction

  logic       rd_x, rd_y, rd_sel, rd_sel_q;
  logic [8:0] raddr_x, raddr_y;
  coeff_t     ram_x, ram_y;

  logic       wr_x, wr_y, wr_sel;
  logic [8:0] waddr_x, waddr_y;
  coeff_t     wdata_x, wdata_y;

  logic       wr_q;
  logic [8:0] waddr_x_q, waddr_y_q;
  coeff_t     out_x_q, out_y_q;

  always_comb begin
    rd_x    = 1'b0;
    rd_y    = 1'b0;
    raddr_x = host_addr_i;
    raddr_y = host_addr_i ^ 9'd1;
    unique case (state_q)
      StIdle: rd_x = host_req_i && !host_we_i;
      StBfly: begin
        rd_x    = 1'b1;
        rd_y    = 1'b1;
        raddr_x = {1'b0, bfly_a};
        raddr_y = {1'b0, bfly_b};
      end
      StMul: begin
        rd_x    = (phase_q <= 3'd1);
        rd_y    = (phase_q <= 3'd1);
        raddr_x = {phase_q[0], cnt_q, 1'b0};    // phase 0: A, phase 1: B
        raddr_y = {phase_q[0], cnt_q, 1'b1};
      end
      StWipe: begin                           // row 0, once it is cleared
        rd_x    = layer_q[0];
        rd_y    = layer_q[0];
        raddr_x = 9'd0;
        raddr_y = 9'd1;
      end
      default: ;
    endcase
  end

  always_comb begin
    if (wipe) begin
      wr_x    = 1'b1;
      wr_y    = 1'b1;
      waddr_x = {layer_q[0], cnt_q, 1'b0};
      waddr_y = {layer_q[0], cnt_q, 1'b1};
      wdata_x = '0;
      wdata_y = '0;
    end else if (busy_o) begin
      wr_x    = wr_q;
      wr_y    = wr_q;
      waddr_x = waddr_x_q;
      waddr_y = waddr_y_q;
      wdata_x = out_x_q;
      wdata_y = out_y_q;
    end else begin
      wr_x    = host_req_i && host_we_i;
      wr_y    = 1'b0;
      waddr_x = host_addr_i;
      waddr_y = host_addr_i ^ 9'd1;
      wdata_x = host_wdata_i;
      wdata_y = host_wdata_i;
    end
  end

  assign rd_sel = bank_of(raddr_x);
  assign wr_sel = bank_of(waddr_x);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni)   rd_sel_q <= 1'b0;
    else if (rd_x) rd_sel_q <= rd_sel;
  end

  coeff_t bank_rdata [2];

  for (genvar g = 0; g < 2; g++) begin : gen_bank
    localparam logic Bank = 1'(g);
    prim_ram_1r1w #(.Width(CoeffW), .Depth(256)) u_ram (
      .clk_i,
      .re_i    ((rd_sel == Bank) ? rd_x : rd_y),
      .raddr_i (row_of((rd_sel == Bank) ? raddr_x : raddr_y)),
      .rdata_o (bank_rdata[g]),
      .we_i    ((wr_sel == Bank) ? wr_x : wr_y),
      .waddr_i (row_of((wr_sel == Bank) ? waddr_x : waddr_y)),
      .wdata_i ((wr_sel == Bank) ? wdata_x : wdata_y)
    );
  end

  assign ram_x        = bank_rdata[rd_sel_q];
  assign ram_y        = bank_rdata[~rd_sel_q];
  assign host_rdata_o = busy_o ? '0 : ram_x;

  // ------------------------------------------------------------------
  // Multiplier issue
  // ------------------------------------------------------------------
  // Butterfly read issued in cycle t reaches the multiplier in t+1.
  logic       bfly_vld_q;
  logic [8:0] bfly_a_q, bfly_b_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) bfly_vld_q <= 1'b0;
    else         bfly_vld_q <= (state_q == StBfly);
  end

  // Basemul pair p, with phase 0 in cycle t:
  //   t: read A   t+1: read B   t+2: a1*b1   t+3: a0*b0   t+4: a0*b1
  //   t+5: a1*b0  t+6: (a1*b1)*zeta   t+11: write
  // The last two overlap phases 0 and 1 of the next pair. The RAM output still
  // holds B in t+5, and A is kept in a0_q/a1_q.
  coeff_t a0_q, a1_q;
  logic   mul_run, prev_vld;

  assign mul_run  = (state_q == StMul);
  assign prev_vld = (mul_run && cnt_q != '0) || (state_q == StMulDrain);

  always_ff @(posedge clk_i) begin
    bfly_a_q <= {1'b0, bfly_a};
    bfly_b_q <= {1'b0, bfly_b};
    if (mul_run && phase_q == 3'd1) begin
      a0_q <= ram_x;
      a1_q <= ram_y;
    end else if (wipe) begin
      a0_q <= '0;
      a1_q <= '0;
    end
  end

  coeff_t mul_a, mul_b, mul_r;
  pipe_t  issue;
  pipe_t  pipe_q [MulLat];

  always_comb begin
    issue        = '0;
    issue.addr_a = {1'b0, prev_q, 1'b0};
    issue.addr_b = {1'b0, prev_q, 1'b1};
    issue.neg    = prev_q[0];
    mul_a        = '0;
    mul_b        = '0;

    if (bfly_vld_q) begin
      issue.slot   = SlotBfly;
      issue.addr_a = bfly_a_q;
      issue.addr_b = bfly_b_q;
      mul_b        = zeta_q;
      if (op_q == OpInv) begin
        mul_a      = sub_q(ram_y, ram_x);
        issue.side = add_q(ram_x, ram_y);
      end else begin
        mul_a      = ram_y;
        issue.side = ram_x;
      end
    end else if (phase_q == 3'd0 && prev_vld) begin
      issue.slot = Slot10;
      mul_a      = a1_q;
      mul_b      = ram_x;
    end else if (phase_q == 3'd1 && prev_vld) begin
      issue.slot = SlotZ;
      mul_a      = mul_r;           // a1*b1, issued exactly MulLat cycles ago
      mul_b      = zeta_q;
    end else if (mul_run) begin
      unique case (phase_q)
        3'd2: begin issue.slot = Slot11; mul_a = a1_q; mul_b = ram_y; end
        3'd3: begin issue.slot = Slot00; mul_a = a0_q; mul_b = ram_x; end
        3'd4: begin issue.slot = Slot01; mul_a = a0_q; mul_b = ram_y; end
        default: ;
      endcase
    end
  end

  ntt_mulmod u_mul (.clk_i, .a_i(mul_a), .b_i(mul_b), .r_o(mul_r));

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      for (int unsigned i = 0; i < MulLat; i++) pipe_q[i] <= '0;
    end else begin
      pipe_q[0] <= issue;
      for (int unsigned i = 1; i < MulLat; i++) pipe_q[i] <= pipe_q[i-1];
    end
  end

  // ------------------------------------------------------------------
  // Result stage
  // ------------------------------------------------------------------
  pipe_t  res;
  coeff_t m00_q, m01_q;

  assign res = pipe_q[MulLat-1];

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) wr_q <= 1'b0;
    else         wr_q <= (res.slot == SlotBfly) || (res.slot == SlotZ);
  end

  always_ff @(posedge clk_i) begin
    waddr_x_q <= res.addr_a;
    waddr_y_q <= res.addr_b;
    unique case (res.slot)
      SlotBfly: begin
        // Halving in each of the 7 inverse layers gives the 1/128 scaling.
        out_x_q <= (op_q == OpInv) ? half_q(res.side) : add_q(res.side, mul_r);
        out_y_q <= (op_q == OpInv) ? half_q(mul_r)    : sub_q(res.side, mul_r);
      end
      Slot00:  m00_q   <= mul_r;
      Slot01:  m01_q   <= mul_r;
      Slot10:  out_y_q <= add_q(m01_q, mul_r);
      SlotZ:   out_x_q <= res.neg ? sub_q(m00_q, mul_r) : add_q(m00_q, mul_r);
      default: if (wipe) begin
        // The multiplier pipeline clears itself: its inputs are 0 when idle
        out_x_q <= '0;
        out_y_q <= '0;
        m00_q   <= '0;
        m01_q   <= '0;
      end
    endcase
  end

endmodule
