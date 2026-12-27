`default_nettype none
`timescale 1ns/1ps

// data_ram.sv - 32 KiB (compact 16 KiB) word-addressed Data RAM at 0x0001_4000
//
// Mirrors the boot_rom read interface (rvalid one cycle after req, registered
// rdata) and supports byte-enable writes.

module data_ram #(parameter bit Compact = 0) (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         req,
    input  wire         we,
    input  wire  [3:0]  be,
    input  wire  [31:0] addr,
    input  wire  [31:0] wdata,
    output logic        rvalid,
    output logic [31:0] rdata
);
    localparam integer AddrBits = Compact ? 12 : 13;
    localparam integer Words = 1 << AddrBits;
`ifdef QUARC_SE_SKY130
    always_ff @(posedge clk) rvalid <= rst_n && req;
    quarc_sky130_bank #(.Depth(Words)) storage (
        .clk(clk), .read_en(rst_n && req && !we), .write_en(rst_n && req && we),
        .addr(addr[AddrBits+1:2]), .be(be), .wdata(wdata), .rdata(rdata)
    );
`else
    logic [31:0] mem [0:Words-1];

`ifndef SYNTHESIS
    // Simulation only: real SRAM powers up undefined, so firmware must
    // initialise what it reads.
    integer i;
    initial for (i = 0; i < Words; i = i + 1) mem[i] = 32'h0;
`endif

    always_ff @(posedge clk) begin
        if (req && we) begin
            if (be[0]) mem[addr[AddrBits+1:2]][7:0]   <= wdata[7:0];
            if (be[1]) mem[addr[AddrBits+1:2]][15:8]  <= wdata[15:8];
            if (be[2]) mem[addr[AddrBits+1:2]][23:16] <= wdata[23:16];
            if (be[3]) mem[addr[AddrBits+1:2]][31:24] <= wdata[31:24];
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rvalid <= 1'b0;
            rdata  <= 32'h0;
        end else begin
            rvalid <= req;
            if (req)
                rdata <= mem[addr[AddrBits+1:2]];
            else
                rdata <= 32'h0;
        end
    end

`endif
endmodule

`default_nettype wire
