// SPDX-License-Identifier: Apache-2.0
// Simulation only. The driver sees APB, never private session words.
`default_nettype none
`timescale 1ns/1ps
module tb_crypto_driver_soc (
    input wire clk, grant, abort_req, transition,
    input wire sel, en, wr,
    input wire [7:0] addr,
    input wire [31:0] wd,
    output wire ready, err, irq,
    output wire [31:0] rd,
    // Test sequencer only, outside the C driver.
    input wire [2:0] check_session,
    output wire booted, provisioned, running,
    output logic [3:0] starts = 0
);
    `include "formal/pmp_policy.svh"
    wire timeout_fault;
    quarc_top dut (
        .clk_25mhz(clk), .uart_rx(1'b1), .uart_tx(), .spi_sck(1'b0),
        .spi_mosi(1'b0), .spi_miso(), .spi_cs_n(1'b1), .led(),
        .access_i(grant), .abort_i(abort_req), .slot_mask(8'h03),
        .timeout_o(timeout_fault), .lc_transition(transition),
        .lc_authorized(1'b1), .lc_root_valid(1'b1), .lc_target(2'd1),
        .psel(sel), .penable(en), .pwrite(wr), .paddr(addr),
        .pprot(3'b001), .pstrb(wr ? 4'hf : 4'h0), .pwdata(wd),
        .pready(ready), .pslverr(err), .irq(irq), .prdata(rd)
    );
    assign booted = dut.confirmed && !dut.u_bus.service.wipe;
    assign provisioned = dut.policy_state == 1 && dut.u_bus.lc_done;
    assign running = dut.u_bus.u_kem.start;

    // Same deterministic stream as tb_crypto_soc, preserving valid/ready.
    logic [31:0] entropy_word = 370;
    logic [31:0] expected[0:871];
    initial $readmemh("kat/kem_private.mem", expected);
    always @(negedge clk) force dut.u_bus.kem_word = entropy_word;
    wire [255:0] session = dut.u_bus.session0 ^ dut.u_bus.session1;
    logic revoked = 0;
    always @(posedge clk) begin
        if (dut.u_bus.kem_ready && dut.u_bus.kem_valid)
            entropy_word <= entropy_word + 1;
        if (running) starts <= starts + 1;
        if (timeout_fault || dut.boot_failed || (dut.rst_n && dut.data_rvalid && dut.data_err))
            $fatal(1,"unexpected private service fault");
        if ((dut.boot_confirm || dut.confirmed) &&
            (dut.u_ibex.u_ibex_core.csr_pmp_cfg !== Config ||
             dut.u_ibex.u_ibex_core.csr_pmp_addr !== Regions ||
             dut.u_ibex.u_ibex_core.csr_pmp_mseccfg !== 3'b011))
            $fatal(1,"PMP map at boot");
        if (irq && (!dut.confirmed || !dut.u_bus.kem_idle)) $fatal(1,"early report");
        if (check_session != 0) begin
            if (!dut.u_bus.session_valid) $fatal(1,"missing session");
            for (int j=0; j<8; j++)
                if (session[j*32+:32] !== expected[(check_session == 4 ? 864 :
                        568 + (int'(check_session)-1)*8) + j])
                    $fatal(1,"session mismatch for case %0d",check_session);
        end
        if (abort_req) begin
            revoked <= 1;
            if (dut.rst_n || irq || dut.u_bus.session_valid || rd != 0)
                $fatal(1,"abort failed to isolate service");
        end else if (revoked && booted) begin
            if (dut.u_bus.slot_valid || dut.u_bus.session_valid || irq || dut.policy_state != 1)
                $fatal(1,"stale state after abort");
            revoked <= 0;
        end
    end
endmodule
`default_nettype wire
