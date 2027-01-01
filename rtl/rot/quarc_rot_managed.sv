// SPDX-License-Identifier: CERN-OHL-P-2.0
// One protected policy port. Only cold reset can change its owner.
`default_nettype none
`timescale 1ns/1ps
module quarc_rot_managed #(
    parameter logic [31:0] MinimumVersion = 1,
    parameter integer TimeoutBits = 20
) (
    input wire clk_i, cold_ni, rst_ni, abort_i,
    input wire factory_i, factory_grant_i, eligible_i, isolated_i, init_start_i,
    input wire [31:0] init_floor_i,
    output wire init_ready_o, init_done_o, fault_o,
    output wire req_o, write_o,
    output wire [2:0] addr_o,
    output wire [31:0] wdata_o,
    input wire idle_i, done_i, error_i,
    input wire [31:0] rdata_i,
    input wire trust_valid_i, pmp_locked_i, ram_locked_i, wipe_done_i,
    output wire wipe_req_o, debug_enable_o, rom_enable_o, app_enable_o,
    output wire start_ready_o, verify_ready_o, trial_o, healthy_o, confirmed_o,
    input wire start_i,
    input wire [31:0] attempt_i,
    input wire [1:0] source_i,
    input wire [255:0] image_i,
    input wire verdict_valid_i, signature_ok_i, key_allowed_i,
    input wire [31:0] verdict_attempt_i, version_i,
    input wire [1:0] verdict_source_i,
    input wire [255:0] verdict_image_i,
    input wire health_valid_i, health_ok_i,
    input wire [31:0] health_attempt_i,
    input wire commit_i, recovery_ok_i,
    input wire [31:0] commit_attempt_i, recovery_version_i,
    output wire [1:0] lifecycle_o,
    output wire [31:0] floor_o,
    output wire [3:0] failure_o
);
    typedef enum logic [1:0] {Select, Runtime, Factory, Halt} owner_t;
    owner_t owner;
    wire live = cold_ni && rst_ni && !abort_i;
    wire authorized = factory_grant_i && eligible_i && isolated_i;
    wire mismatch = (owner == Factory && (!factory_i || !authorized)) ||
                    (owner == Runtime && factory_i);
    wire invalid = mismatch || (init_start_i && owner != Factory);
    wire runtime = live && owner == Runtime && !invalid;
    wire factory = live && owner == Factory && !invalid;
    wire init_req, init_write, init_fault;
    wire run_req, run_write, run_fault, valid, ack, selector_we;
    wire [2:0] init_addr, run_addr;
    wire [31:0] init_data, run_data;
    wire [1:0] selector, bank_we, selector_data;
    wire [67:0] bank0, bank1, bank_data;

    always_ff @(posedge clk_i) begin
        if (!cold_ni) owner <= Select;
        else if (invalid) owner <= Halt;
        else if (live && owner == Select) begin
            if (!factory_i) owner <= Runtime;
            else if (authorized) owner <= Factory;
            else owner <= Halt;
        end
    end

    // Both clients drain stale completions before their first access.
    quarc_policy_init #(.MinimumVersion(MinimumVersion), .TimeoutBits(TimeoutBits)) u_init (
        .rst_ni(factory), .floor_i(init_floor_i), .start_i(init_start_i),
        .ready_o(init_ready_o), .done_o(init_done_o), .fault_o(init_fault),
        .complete_i(done_i), .req_o(init_req), .write_o(init_write),
        .addr_o(init_addr), .wdata_o(init_data), .*
    );
    quarc_policy_nvm #(.TimeoutBits(TimeoutBits)) u_adapter (
        .rst_ni(runtime), .storage_valid_o(valid), .storage_error_o(run_fault),
        .program_ack_o(ack), .bank0_o(bank0), .bank1_o(bank1), .selector_o(selector),
        .bank_we_i(bank_we), .bank_data_i(bank_data), .selector_we_i(selector_we),
        .selector_data_i(selector_data), .req_o(run_req), .write_o(run_write),
        .addr_o(run_addr), .wdata_o(run_data), .*
    );
    quarc_rot_v1 #(.MinimumVersion(MinimumVersion)) u_policy (
        .rst_ni(runtime), .storage_valid_i(valid), .storage_error_i(run_fault),
        .program_ack_i(ack), .bank0_i(bank0), .bank1_i(bank1), .selector_i(selector),
        .bank_we_o(bank_we), .bank_data_o(bank_data), .selector_we_o(selector_we),
        .selector_data_o(selector_data), .*
    );

    assign fault_o = live && (owner == Halt || invalid || init_fault || run_fault);
    assign req_o = factory ? init_req : runtime && run_req;
    assign write_o = factory ? init_write : runtime && run_write;
    assign addr_o = !req_o ? 0 : factory ? init_addr : run_addr;
    assign wdata_o = !write_o ? 0 : factory ? init_data : run_data;

`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk_i) begin
        past_valid <= 1;
        if (!past_valid) assume(!cold_ni);
        if (past_valid) begin
            if ($past(cold_ni && owner == Runtime)) assert(owner == Runtime || owner == Halt);
            if ($past(cold_ni && owner == Factory)) assert(owner == Factory || owner == Halt);
            if ($past(cold_ni && (invalid || owner == Halt))) assert(owner == Halt);
            assert(!(init_req && run_req));
            if (!live || fault_o) assert(!(req_o || write_o || rom_enable_o || app_enable_o));
            // Written from the pins, so a fault in the local live term cannot hide.
            if (!cold_ni || !rst_ni || abort_i)
                assert(!(req_o || write_o || rom_enable_o || app_enable_o || start_ready_o ||
                         verify_ready_o || trial_o || healthy_o || confirmed_o || init_ready_o || init_done_o));
            if (!runtime) assert(!(rom_enable_o || app_enable_o || confirmed_o || run_req));
            if (!factory) assert(!(init_req || init_done_o || init_ready_o));
            if (req_o) assert(addr_o < 7 && (factory || runtime));
            if (write_o) assert(req_o && (runtime || (factory && authorized)));
            if (factory && write_o) assert(addr_o <= 2 || addr_o == 6);
            if (!write_o) assert(wdata_o == 0);
            assert(!debug_enable_o);
            cover(init_done_o);
            cover(rom_enable_o);
            cover(owner == Halt);
        end
    end
`endif
endmodule
`default_nettype wire
