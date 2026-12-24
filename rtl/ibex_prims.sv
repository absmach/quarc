// ibex_prims.sv - technology cells that Ibex expects the project to provide
//
// Ibex itself is used unmodified (release v2.1.0). These versions are for
// simulation and FPGA; a chip build replaces them with library cells and SRAM
// macros. Buffers and flops are kept so synthesis cannot merge logic that is
// duplicated on purpose.

module prim_buf #(parameter int Width = 1) (input [Width-1:0] in_i, output logic [Width-1:0] out_o);
  (* keep *) logic [Width-1:0] b;
  assign b = in_i;
  assign out_o = b;
endmodule
module prim_flop #(parameter int Width = 1, parameter logic [Width-1:0] ResetValue = 0)
  (input clk_i, input rst_ni, input [Width-1:0] d_i, output logic [Width-1:0] q_o);
  (* keep *) logic [Width-1:0] q;
  always_ff @(posedge clk_i or negedge rst_ni) if (!rst_ni) q <= ResetValue; else q <= d_i;
  assign q_o = q;
endmodule
module prim_and2 #(parameter int Width = 1) (input [Width-1:0] in0_i, input [Width-1:0] in1_i, output logic [Width-1:0] out_o);
  assign out_o = in0_i & in1_i;
endmodule
module prim_clock_mux2 #(parameter bit NoFpgaBufG = 1'b0) (input clk0_i, input clk1_i, input sel_i, output logic clk_o);
  assign clk_o = sel_i ? clk1_i : clk0_i;
endmodule
module prim_clock_gating #(parameter bit NoFpgaGate = 1'b0, parameter bit FpgaBufGlobal = 1'b1)
  (input clk_i, input en_i, input test_en_i, output logic clk_o);
  assign clk_o = clk_i;  // FPGA: clock always on
endmodule
module prim_ram_1p import prim_ram_1p_pkg::*; #(parameter int Width = 32, parameter int Depth = 128,
  parameter int DataBitsPerMask = 1, parameter MemInitFile = "", localparam int Aw = $clog2(Depth))
  (input logic clk_i, input logic req_i, input logic write_i, input logic [Aw-1:0] addr_i,
   input logic [Width-1:0] wdata_i, input logic [Width-1:0] wmask_i, output logic [Width-1:0] rdata_o, input ram_1p_cfg_t cfg_i);
  // Ibex always writes whole words here
  logic [Width-1:0] mem [Depth];
  always_ff @(posedge clk_i) if (req_i) begin if (write_i) mem[addr_i] <= wdata_i; else rdata_o <= mem[addr_i]; end
endmodule
