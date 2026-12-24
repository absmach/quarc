// prim_ram_1r1w.sv - RAM with one synchronous read port and one write port
//
// The only place the NTT infers memory: replace this module with an SRAM macro
// wrapper for ASIC builds. rdata_o holds its value while re_i is low. Reading
// and writing the same address in one cycle is not allowed.

module prim_ram_1r1w #(
  parameter int unsigned Width = 12,
  parameter int unsigned Depth = 256,
  localparam int unsigned AddrW = $clog2(Depth)
) (
  input  logic             clk_i,
  input  logic             re_i,
  input  logic [AddrW-1:0] raddr_i,
  output logic [Width-1:0] rdata_o,
  input  logic             we_i,
  input  logic [AddrW-1:0] waddr_i,
  input  logic [Width-1:0] wdata_i
);

  logic [Width-1:0] mem [Depth];

  always_ff @(posedge clk_i) begin
    if (re_i) rdata_o <= mem[raddr_i];
    if (we_i) mem[waddr_i] <= wdata_i;
  end

`ifndef SYNTHESIS
  always_ff @(posedge clk_i) begin
    if (re_i && we_i) begin
      a_no_collision: assert (raddr_i != waddr_i)
        else $error("ERROR: RAM read/write collision at %0d", raddr_i);
    end
  end
`endif

endmodule
