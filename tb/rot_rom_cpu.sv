// SPDX-License-Identifier: Apache-2.0
// Test-only, one-cycle ROM / scratch / snapshot bus. After a reset
// handoff, the application can only fetch from the window and signal a marker.
`default_nettype none
`timescale 1ns/1ps
module rot_rom_cpu #(parameter string Metadata = "build/rot-rom.meta") (
    input wire clk, run, corrupt,
    input wire application,
    input wire [31:0] attempt, words, minimum,
    output wire fetch, marker,
    output wire [31:0] fetch_offset,
    input wire [1:0] source,
    input wire [255:0] digest,
    output wire ram_read,
    input wire ram_valid,
    input wire [31:0] ram_word,
    output wire write,
    output wire [31:0] addr, data,
    output wire [3:0] be
);
    logic [31:0] rom[0:8191], scratch[0:4095], meta[0:27];
    initial begin
        $readmemh("build/rot-rom.code",rom);
        $readmemh(Metadata,meta);
    end
    wire ireq, dreq, we;
    wire [31:0] pc;
    logic ivalid, dvalid;
    logic [31:0] instruction, rdata;
    wire [11:0] ram_index = addr[13:2];
    assign fetch = run && application && ireq;
    assign fetch_offset = (pc - 32'h3001_0000) >> 2;
    assign marker = run && application && dreq && we && be == 15 &&
                    addr == 32'h5000_0000 && data == 32'h51;
    assign ram_read = run && !application && dreq && !we && addr[31:14] == 18'h0c004;
    logic ram_pending;
    assign write = run && !application && dreq && we && addr[31:8] == 24'h400000;
    wire [7:0] index = addr[9:2];
    wire [31:0] chunk = digest[255-32*(index-14)-:32];
    always_ff @(posedge clk) begin
        ivalid <= run && ireq;
        dvalid <= run && dreq;
        ram_pending <= ram_read;
        if (run && ram_pending && !ram_valid) $fatal(1,"missing image response");
        if (run && application && ivalid && !ram_valid) $fatal(1,"missing instruction");
        if (run && !application && ireq) begin
            if (pc[31:15] != 17'h02000) $fatal(1,"FAIL: fetch outside ROM");
            instruction <= rom[pc[14:2]];
        end
        if (run && application && dreq && !marker) $fatal(1,"application bus violation");
        if (run && !application && dreq) begin
            if (addr[31:14] == 18'h08000) begin
                rdata <= scratch[ram_index];
                for (int i=0;i<4;i++) if (we && be[i])
                    scratch[ram_index][8*i+:8] <= data[8*i+:8];
            end else if (we) begin
                if (!write) $fatal(1,"FAIL: unexpected write %h",addr);
            end else if (addr[31:15] == 17'h02000) rdata <= rom[addr[14:2]];
            else if (addr[31:14] == 18'h0c004) rdata <= 0;
            else if (addr[31:10] == (32'h3000_0000 >> 10) && index < 42) begin
                case (index)
                    0: rdata <= attempt;
                    1: rdata <= {30'b0,source};
                    2: rdata <= words;
                    3: rdata <= minimum;
                    4: rdata <= 7;
                    5: rdata <= 0;
                    default: begin
                        if (index < 14) rdata <= meta[index-6];
                        else if (index < 22) rdata <= {chunk[7:0],chunk[15:8],chunk[23:16],chunk[31:24]};
                        else rdata <= meta[index-14] ^ {31'd0,corrupt && index == 41};
                    end
                endcase
            end else $fatal(1,"FAIL: unexpected read %h",addr);
        end
    end

    // Slow multiply configuration for this fixture.
    ibex_top #(.RV32M(1), .RegFile(0), .PMPEnable(1'b1), .PMPNumRegions(16)) cpu (
        .clk_i(clk), .rst_ni(run), .boot_addr_i(application ? 32'h3001_0000 : 32'h1000_0000),
        .test_en_i(1'b0), .scan_rst_ni(1'b1), .ram_cfg_i('0), .hart_id_i('0),
        .instr_req_o(ireq), .instr_gnt_i(ireq), .instr_rvalid_i(application ? ram_valid : ivalid),
        .instr_addr_o(pc), .instr_rdata_i(application ? ram_word : instruction), .instr_rdata_intg_i('0), .instr_err_i(1'b0),
        .data_req_o(dreq), .data_gnt_i(dreq), .data_rvalid_i(dvalid),
        .data_we_o(we), .data_be_o(be), .data_addr_o(addr), .data_wdata_o(data),
        .data_rdata_i(application ? 32'b0 : ram_valid ? ram_word : rdata), .data_rdata_intg_i('0), .data_err_i(1'b0),
        .irq_software_i(1'b0), .irq_timer_i(1'b0), .irq_external_i(1'b0),
        .irq_fast_i('0), .irq_nm_i(1'b0), .scramble_key_valid_i(1'b0),
        .scramble_key_i('0), .scramble_nonce_i('0), .debug_req_i(1'b0),
        .fetch_enable_i(4'b0101)
    );
endmodule
`default_nettype wire
