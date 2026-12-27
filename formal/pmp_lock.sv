// SPDX-License-Identifier: Apache-2.0
// Exercise the real Ibex CSR bank. Leave CSR operations unconstrained
// for the invariant. For reachability, drive the ROM's initialization.
`default_nettype none
module pmp_lock(input wire clk, rst_n, input wire [11:0] addr,
                input wire [31:0] data, input wire [1:0] op);
    `include "pmp_policy.svh"
    wire [95:0] cfg;
    wire [543:0] regions;
    wire [2:0] security;
    wire installed = cfg == Config && regions == Regions && security == 3'b011;
    reg past_valid = 0;
    always @(posedge clk) begin
        past_valid <= 1;
        if (past_valid && rst_n && $past(rst_n && installed))
            assert(installed);
    end

`ifdef REACH
    reg [3:0] step = 0;
    reg [43:0] setup [0:10];
    initial $readmemh("pmp_setup.mem", setup);
    always @(posedge clk) begin
        step <= step + 1'b1;
        assume(rst_n == (step != 0));
        if (step >= 1 && step <= 11) assume(op == 1 && {addr,data} == setup[step-1]);
        cover(step == 12 && installed);
    end
`endif

    ibex_cs_registers #(.PMPEnable(1), .PMPNumRegions(16), .PMPGranularity(0),
                        .MHPMCounterNum(0)) bank (
        .clk_i(clk), .rst_ni(rst_n), .csr_access_i(1'b1), .csr_op_en_i(1'b1),
        .csr_addr_i(addr), .csr_op_i(op), .csr_wdata_i(data),
        .csr_pmp_cfg_o(cfg), .csr_pmp_addr_o(regions), .csr_pmp_mseccfg_o(security),
        .csr_restore_mret_i(1'b0), .csr_restore_dret_i(1'b0),
        .csr_save_cause_i(1'b0), .debug_mode_i(1'b0), .debug_mode_entering_i(1'b0),
        .debug_csr_save_i(1'b0), .csr_mtvec_init_i(1'b0), .nmi_mode_i(1'b0),
        .hart_id_i(0), .boot_addr_i(0), .irq_software_i(1'b0), .irq_timer_i(1'b0),
        .irq_external_i(1'b0), .irq_fast_i(15'b0), .debug_cause_i(3'b0),
        .pc_if_i(0), .pc_id_i(0), .pc_wb_i(0), .ic_scr_key_valid_i(1'b0),
        .csr_save_if_i(1'b0), .csr_save_id_i(1'b0), .csr_save_wb_i(1'b0),
        .csr_mcause_i(7'b0), .csr_mtval_i(0), .instr_ret_i(1'b0),
        .instr_ret_compressed_i(1'b0), .instr_ret_spec_i(1'b0),
        .instr_ret_compressed_spec_i(1'b0), .iside_wait_i(1'b0),
        .jump_i(1'b0), .branch_i(1'b0), .branch_taken_i(1'b0),
        .mem_load_i(1'b0), .mem_store_i(1'b0), .dside_wait_i(1'b0),
        .mul_wait_i(1'b0), .div_wait_i(1'b0)
    );
endmodule
`default_nettype wire
