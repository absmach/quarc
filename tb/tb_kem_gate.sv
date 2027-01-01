// Each revocation input must hide a live session in the same cycle, before
// any register has reacted. Uses the retained-key build of kem_private.
`timescale 1ns/1ps
`default_nettype none
module tb_kem_gate;
    logic clk=0, rst_n=0, cold_n=0, wipe_all=0, retain_grant=1, entropy_fail=0;
    always #5 clk = !clk;
    wire session_valid, storage_fault, wipe_done, restoring, idle, slot_valid, commit;
    wire [255:0] session0, session1;
    kem_private dut (
        .clk, .rst_n, .cold_n, .wipe_all, .retain_grant, .restore_allowed(1'b0),
        .storage_fault, .wipe_done, .restoring, .command_allowed(1'b1), .idle, .slot_valid, .commit,
        .bus_req(1'b0), .bus_we(1'b0), .bus_be(4'b0), .bus_addr(8'b0), .bus_wdata(0), .bus_rdata(),
        .bus_ack(), .irq_done(), .irq_error(), .entropy_valid(1'b1), .entropy_fail,
        .entropy_word(32'h1234), .entropy_ready(), .session_valid, .session0, .session1
    );
    integer n;
    initial begin
        repeat (3) @(negedge clk);
        cold_n=1; rst_n=1;
        for (n=0;n<20000 && !idle;n=n+1) @(negedge clk);
        if (!idle || session_valid) $fatal(1,"start");
        for (n=0;n<4;n=n+1) begin
            // Model a completed session. Its value only has to be nonzero.
            force dut.session_live = 1;
            force dut.result0 = 256'h55;
            force dut.result1 = 256'haa;
            #1;
            if (!session_valid || session0 !== 256'h55 || session1 !== 256'haa) $fatal(1,"no session");
            case (n)
                0: entropy_fail=1;
                1: wipe_all=1;
                2: retain_grant=0;
                default: rst_n=0;
            endcase
            #1;
            if (session_valid || {session0,session1} !== 0) $fatal(1,"session visible after revocation %0d",n);
            entropy_fail=0; wipe_all=0; retain_grant=1; rst_n=1;
            #1;
        end
        $display("PASS: entropy fault, wipe, grant and reset hide the session at once");
        $finish;
    end
endmodule
`default_nettype wire
