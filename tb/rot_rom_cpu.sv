// SPDX-License-Identifier: Apache-2.0
// Test-only, one-cycle ROM / scratch / snapshot bus. After a user-mode
// handoff, the application can only fetch from the window and signal a marker.
`default_nettype none
`timescale 1ns/1ps
module rot_rom_cpu #(
    parameter string Metadata = "build/rot-rom.meta",
    parameter string Code = "build/rot-rom.code"
) (
    input wire clk, run, corrupt,
    input wire application, update, restoring, damage_backup,
    input wire [255:0] backup_digest,
    input wire [31:0] attempt, words, minimum,
    output wire fetch, marker, protected_map, denied_probe,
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
    logic [31:0] backup[0:63], backup_meta[0:27], old_meta[0:27];
    initial begin
        $readmemh(Code,rom);
        if (update) begin
            $readmemh("build/rot-rom.oldmeta",old_meta);
            $readmemh("build/rot-rom.releasemeta",meta);
            $readmemh("build/rot-rom.rescue",backup);
            $readmemh("build/rot-rom.rescuemeta",backup_meta);
        end else $readmemh(Metadata,meta);
    end
    wire ireq, dreq, we;
    wire [31:0] pc;
    logic ivalid, dvalid;
    logic [31:0] instruction, rdata;
    wire [11:0] ram_index = addr[13:2];
    // Simulation-only observation of the pinned Ibex CSR outputs. Region
    // order is high to low in the flattened core. L=0 selects U under MML.
    wire map_ok = cpu.u_ibex_core.csr_pmp_mseccfg == 3 &&
        cpu.u_ibex_core.csr_pmp_cfg == {6'h3d,6'h3b,6'h39,6'h39,
                                        6'h3b,6'h1c,6'h1b,6'h39,6'h39,{7{6'h20}}} &&
        cpu.u_ibex_core.csr_pmp_addr[543 -: 306] ==
            {32'h04000fff,2'b0,32'h080007ff,2'b0,32'h0c00001f,2'b0,
             32'h0c0047ff,2'b0,32'h1000003f,2'b0,32'h0c00801f,2'b0,32'h14000000,2'b0,
             32'h0c00c01f,2'b0,32'h0c0107ff,2'b0};
    wire user_mode = cpu.u_ibex_core.priv_mode_id == 0;
    wire ack = run && !application && !user_mode && dreq && we && be == 15 &&
               addr == 32'h4000_0100 && data == 1;
    logic checked;
    always_ff @(posedge clk) begin
        if (!run) checked <= 0;
        else if (ack) begin
            if (checked || !map_ok) $fatal(1,"invalid PMP readback");
            checked <= 1;
        end
    end
    assign protected_map = checked && map_ok;
    assign denied_probe = run && application && user_mode && !we &&
                          cpu.u_ibex_core.data_req_out && cpu.u_ibex_core.pmp_req_err[2] &&
                          !dreq && addr == 32'h2000_0000;
    wire in_window = pc[31:8] == 24'h300200;
    assign fetch = run && application && protected_map && ireq && in_window;
    assign fetch_offset = (pc - 32'h3002_0000) >> 2;
    assign marker = run && application && user_mode && dreq && we && be == 15 &&
                    addr == 32'h5000_0000 && data == (restoring ? 32'h50 + {30'b0,source} : 32'h51);
    assign ram_read = run && !application && dreq && !we && addr[31:14] == 18'h0c004;
    logic ram_pending, fetch_pending;
    assign write = run && !application && dreq && we && addr[31:8] == 24'h400000;
    wire [7:0] index = addr[9:2];
    wire backup_snapshot = update && addr[31:8] == 24'h300300;
    wire rescue_key = backup_snapshot || (restoring && source == 2);
    wire old_key = restoring && source == 0;
    wire [255:0] selected_digest = backup_snapshot ? backup_digest : digest;
    wire [31:0] chunk = selected_digest[255-32*(index-14)-:32];
    always_ff @(posedge clk) begin
        ivalid <= run && ireq && !fetch;
        fetch_pending <= fetch;
        dvalid <= run && dreq;
        ram_pending <= ram_read;
        if (run && ram_pending && !ram_valid) $fatal(1,"missing image response");
        if (run && fetch_pending && !ram_valid) $fatal(1,"missing instruction");
        if (run && !fetch && ireq) begin
            if (pc[31:15] != 17'h02000) $fatal(1,"FAIL: fetch outside ROM");
            instruction <= rom[pc[14:2]];
        end
        if (run && user_mode && dreq && !marker) $fatal(1,"application bus violation");
        if (run && !user_mode && dreq && !ack) begin
            if (application && !(we && addr[31:14] == 18'h08000 && data == 0))
                $fatal(1,"unexpected access during wipe %h",addr);
            if (addr[31:14] == 18'h08000) begin
                rdata <= scratch[ram_index];
                for (int i=0;i<4;i++) if (we && be[i])
                    scratch[ram_index][8*i+:8] <= data[8*i+:8];
            end else if (we) begin
                if (!write) $fatal(1,"FAIL: unexpected write %h",addr);
            end else if (addr[31:15] == 17'h02000) rdata <= rom[addr[14:2]];
            else if (addr[31:14] == 18'h0c004) rdata <= 0;
            else if (addr == 32'h3000_00fc) rdata <= {31'b0,update && !restoring};
            else if (update && addr[31:8] == 24'h300400)
                rdata <= backup[addr[7:2]] ^ {31'd0,damage_backup && addr[7:2] == 33};
            else if ((addr[31:8] == 24'h300000 || backup_snapshot) && index < 42) begin
                case (index)
                    0: rdata <= attempt;
                    1: rdata <= backup_snapshot ? 2 : {30'b0,source};
                    2: rdata <= backup_snapshot ? 64 : words;
                    3: rdata <= minimum;
                    4: rdata <= rescue_key ? 4 : update ? 3 : 7;
                    5: rdata <= 0;
                    default: begin
                        if (index < 14) rdata <= rescue_key ? backup_meta[index-6] :
                                                 old_key ? old_meta[index-6] : meta[index-6];
                        else if (index < 22) rdata <= {chunk[7:0],chunk[15:8],chunk[23:16],chunk[31:24]};
                        else if (rescue_key) rdata <= backup_meta[index-14];
                        else if (old_key) rdata <= old_meta[index-14];
                        else rdata <= meta[index-14] ^ {31'd0,corrupt && index == 41};
                    end
                endcase
            end else $fatal(1,"FAIL: unexpected read %h",addr);
        end
    end

    // Slow multiply configuration for this fixture.
    ibex_top #(.RV32M(1), .RegFile(0), .PMPEnable(1'b1), .PMPNumRegions(16)) cpu (
        .clk_i(clk), .rst_ni(run), .boot_addr_i(32'h1000_0000),
        .test_en_i(1'b0), .scan_rst_ni(1'b1), .ram_cfg_i('0), .hart_id_i('0),
        .instr_req_o(ireq), .instr_gnt_i(ireq), .instr_rvalid_i(fetch_pending ? ram_valid : ivalid),
        .instr_addr_o(pc), .instr_rdata_i(fetch_pending ? ram_word : instruction), .instr_rdata_intg_i('0), .instr_err_i(1'b0),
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
