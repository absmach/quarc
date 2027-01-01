// ntt.sv - register interface for the ML-KEM NTT engine (ntt_core)
//
// MMIO (base 0x1000_0800):
//   0x00  CTRL    [2:0] op (1=forward NTT, 2=inverse NTT, 3=basemul,
//                 4=wipe), [4] go
//                 Any CTRL write resets the streaming coefficient pointers.
//   0x04  STATUS  [0] busy, [1] done (cleared by go)
//   0x08  COEFF   streaming 12-bit coefficient port. Each write stores one
//                 coefficient at the auto-incrementing write pointer; each read
//                 returns one and advances the read pointer.
//
// Coefficients must be reduced (0..3328). 0..255 is polynomial A and receives
// every result; 256..511 is basemul operand B. While busy, go and coefficient
// accesses are ignored.
//
// Secrets: split them into two random shares mod q, run each share on its own
// and wipe after each one. This holds for basemul when the other operand is
// public, which is the only case ML-KEM needs.

module ntt
  import ntt_pkg::*;
(
  input  logic        clk,
  input  logic        rst_n,
  // MMIO port (CPU firmware), has priority
  input  logic        bus_req,
  input  logic        bus_we,
  input  logic [7:0]  bus_addr,
  input  logic [31:0] bus_wdata,
  output logic [31:0] bus_rdata,
  output logic        bus_ack,
  // client port (ML-KEM controller), same register interface
  input  logic        c_req,
  input  logic        c_we,
  input  logic [7:0]  c_addr,
  input  logic [31:0] c_wdata,
  output logic [31:0] c_rdata,
  output logic        c_ack,
  output logic        irq_done
);

  localparam logic [7:0] RegCtrl   = 8'h00;
  localparam logic [7:0] RegStatus = 8'h04;
  localparam logic [7:0] RegCoeff  = 8'h08;

  logic        req, we;
  logic [7:0]  addr;
  logic [31:0] wdata;

  assign req   = bus_req | c_req;
  assign we    = bus_req ? bus_we    : c_we;
  assign addr  = bus_req ? bus_addr  : c_addr;
  assign wdata = bus_req ? bus_wdata : c_wdata;

  logic ctrl_wr, coeff_wr, coeff_rd, busy;
  assign ctrl_wr  = req &&  we && (addr == RegCtrl);
  // Ignored while busy, including the cycle in which an operation starts.
  assign coeff_wr = req &&  we && (addr == RegCoeff) && !busy;
  assign coeff_rd = req && !we && (addr == RegCoeff) && !busy;

  logic       core_busy, core_done, start_q, done_q;
  ntt_op_e    op_q;
  logic [8:0] wr_ptr_q, rd_ptr_q;
  coeff_t     rdata;
  assign busy = core_busy | start_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      start_q    <= 1'b0;
      done_q     <= 1'b0;
      op_q       <= OpNone;
      wr_ptr_q   <= '0;
      rd_ptr_q   <= '0;
    end else begin
      start_q    <= 1'b0;
      if (core_done)  done_q   <= 1'b1;
      if (coeff_wr)   wr_ptr_q <= wr_ptr_q + 9'd1;
      // Move with the request. The next read may follow on the next clock.
      if (coeff_rd)   rd_ptr_q <= rd_ptr_q + 9'd1;
      if (ctrl_wr) begin
        wr_ptr_q <= '0;
        rd_ptr_q <= '0;
        if (wdata[4] && !busy) begin
          op_q    <= ntt_op_e'(wdata[2:0]);
          start_q <= 1'b1;
          done_q  <= 1'b0;
        end
      end
    end
  end

  ntt_core u_core (
    .clk_i        (clk),
    .rst_ni       (rst_n),
    .start_i      (start_q),
    .op_i         (op_q),
    .busy_o       (core_busy),
    .done_o       (core_done),
    .host_req_i   (coeff_wr | coeff_rd),
    .host_we_i    (coeff_wr),
    .host_addr_i  (coeff_wr ? wr_ptr_q : rd_ptr_q),
    .host_wdata_i (wdata[11:0]),
    .host_rdata_o (rdata)
  );

  // The response comes one cycle after the request, when the master may already
  // drive another address, so reads are decoded from registered copies.
  logic [7:0] bus_raddr_q, c_raddr_q;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      bus_raddr_q <= '0;
      c_raddr_q   <= '0;
    end else begin
      if (bus_req) bus_raddr_q <= bus_addr;
      if (c_req)   c_raddr_q   <= c_addr;
    end
  end

  function automatic logic [31:0] read_mux(logic [7:0] a, logic [1:0] status, coeff_t coeff);
    unique case (a)
      RegStatus: return {30'b0, status};
      RegCoeff:  return {20'b0, coeff};
      default:   return 32'h0;
    endcase
  endfunction

  assign bus_rdata = read_mux(bus_raddr_q, {done_q, busy}, rdata);
  assign c_rdata   = read_mux(c_raddr_q,   {done_q, busy}, rdata);
  assign bus_ack   = bus_req;
  assign c_ack     = c_req;
  assign irq_done  = done_q;

endmodule
