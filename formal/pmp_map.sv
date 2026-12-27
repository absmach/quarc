// SPDX-License-Identifier: Apache-2.0
// Check the locked policy at the sv2v Ibex PMP interface. Region zero is
// the most significant element of each flattened input array.
`default_nettype none
module pmp_map(input wire [31:0] addr, input wire machine);
    `include "pmp_policy.svh"
    wire [0:2] denied;
    wire [1:0] priv = machine ? 2'b11 : 2'b00;
    ibex_pmp #(.PMPGranularity(0), .PMPNumChan(3), .PMPNumRegions(16)) dut (
        .csr_pmp_cfg_i(Config), .csr_pmp_addr_i(Regions),
        .csr_pmp_mseccfg_i(3'b011), .priv_mode_i({3{priv}}),
        .pmp_req_addr_i({3{2'b00,addr}}),
        // Match the ascending output indices to execute, write and read.
        .pmp_req_type_i({2'b00,2'b01,2'b10}), .pmp_req_err_o(denied)
    );

    wire rom = addr < 32'h8000;
    wire ram = addr >= 32'h14000 && addr < 32'h1c000;
    wire io_page = addr[31:12] == 20'h10000 || addr[31:12] == 20'h20000;
    always @* begin
        assert(!denied[0] == (machine && rom));
        assert(!denied[1] == (machine && (ram || io_page)));
        assert(!denied[2] == (machine && (rom || ram || io_page)));
    end
endmodule
`default_nettype wire
