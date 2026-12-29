// SPDX-License-Identifier: Apache-2.0
// Check every accepted fetch against the real ROM, including back-to-back
// traffic. Dropping the owner grant must invalidate both pipeline stages.
    logic accepted=0, issued=0;
    logic [31:0] accepted_pc, issued_pc;
    integer consecutive_fetches=0;
    always @(posedge clk) begin
        if (!dut.rst_n) begin
            if (dut.instr_gnt || dut.fetch_req || dut.instr_rvalid || dut.instr_err ||
                dut.instr_rdata !== 32'h13) $fatal(1,"fetch outside boot grant");
            accepted <= 0;
            issued <= 0;
        end else begin
            if (dut.instr_gnt !== dut.instr_req || dut.fetch_req !== accepted ||
                dut.u_bus.instr_gnt !== accepted || dut.instr_rvalid !== issued)
                $fatal(1,"fetch pipeline timing");
            if (accepted && dut.fetch_addr !== accepted_pc) $fatal(1,"fetch address");
            if (issued && (dut.instr_err !== (issued_pc[31:15] != 0) ||
                dut.instr_rdata !== (issued_pc[31:15] != 0 ? 32'h13 :
                    dut.u_bus.u_boot_rom.mem[issued_pc[14:2]])))
                $fatal(1,"fetch response at %h",issued_pc);
            if (accepted && dut.instr_gnt) consecutive_fetches <= consecutive_fetches+1;
            accepted <= dut.instr_req;
            accepted_pc <= dut.instr_addr;
            issued <= accepted;
            issued_pc <= accepted_pc;
        end
    end

    task automatic cancel_fetches;
        while (!dut.fetch_req) @(negedge clk);
        access_ok=0;
        #1;
        if (dut.fetch_req || dut.instr_gnt || dut.instr_rvalid) $fatal(1,"pending grant loss");
        @(negedge clk);
        access_ok=1;
        while (!dut.instr_rvalid) @(negedge clk);
        abort_req=1;
        #1;
        if (dut.fetch_req || dut.instr_gnt || dut.instr_rvalid || dut.instr_err ||
            dut.instr_rdata !== 32'h13) $fatal(1,"abort response");
        @(negedge clk);
        abort_req=0;
    endtask
