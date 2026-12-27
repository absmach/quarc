// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_rot_platform;
    logic clk=0, cold=0, req=0, wr=0, ack=0, grant=1, repair=0, error=0;
    logic [31:0] addr=0, data=0, raw=1;
    wire idle, done, fault, launch, erase, program_word;
    always #5 clk=!clk;
    quarc_rot_flash #(.AddrBits(2), .TimeoutBits(3)) flash (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(1'b0),
        .grant_i(grant), .repair_i(repair), .req_i(req), .write_i(wr),
        .addr_i(addr), .wdata_i(data), .idle_o(idle), .done_o(done), .error_o(fault),
        .launch_o(launch), .erase_o(erase), .program_o(program_word),
        .idle_i(!ack), .done_i(ack), .error_i(error), .data_i(raw)
    );
    logic trial=0, progress=0, alert=0, protected_ok=1, result=0, passed=1;
    logic [31:0] tag=3;
    logic [1:0] source=1, reply_source=1;
    wire test_req, valid, ok;
    quarc_rot_supervisor #(.TimeoutBits(3)) supervisor (
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(1'b0),
        .trial_i(trial), .progress_i(progress), .protected_i(protected_ok), .alert_i(alert),
        .attempt_i(32'd3), .source_i(source), .test_o(test_req),
        .result_i(result), .passed_i(passed), .result_attempt_i(tag),
        .result_source_i(reply_source), .health_valid_o(valid), .health_ok_o(ok)
    );
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic sense(input integer selector);
        cold=0; req=0; wr=0; ack=0; addr=0; data=0; grant=1; error=0;
        raw=selector; repair=selector==3; tick(); cold=1; tick();
        if (!idle) $fatal(1,"not drained");
        req=1; tick(); ack=1; #1;
        if (!done) $fatal(1,"selector unavailable");
        tick(); ack=0; wr=1; addr=6;
    endtask
    task automatic reject;
        #1;
        if (launch || done) $fatal(1,"invalid command accepted");
        tick();
        if (!fault) $fatal(1,"missing flash fault");
    endtask
    initial begin
        sense(1); addr=1; reject();
        sense(2); reject();
        sense(3); repair=0; reject();
        sense(1); addr=7; reject();
        sense(1); addr=0; data=2; reject();
        sense(1); addr=11; reject();
        sense(1); tick(); grant=0; ack=1; reject();
        sense(1); tick(); error=1; ack=1; reject();
        sense(1); tick(); addr=7; ack=1; reject();
        sense(1); tick(); ack=1; tick(); ack=0; addr=8; reject();
        sense(1); tick(); repeat (8) tick();
        if (!fault || erase || program_word || done) $fatal(1,"missing timeout");
        $display("PASS: flash isolation, ordering, revoked writes, errors and timeout");
        for (int i=0;i<9;i++) begin
            cold=0; req=0; trial=0; result=0; progress=0; tag=3; source=1;
            reply_source=1; alert=0; protected_ok=1; passed=1; tick();
            cold=1; trial=1; progress=1;
            if (i!=0) begin
                tick();
                if (!test_req) $fatal(1,"missing diagnostic");
                tick();
                if (test_req) $fatal(1,"repeated diagnostic");
            end
            result=1;
            case (i)
                1: tag=2;
                2: reply_source=2;
                3: source=2;
                4: alert=1;
                5: protected_ok=0;
                6: passed=0;
                7: begin result=0; repeat(5) tick(); end
                default: ;
            endcase
            #1;
            if (valid!==1 || ok!==(i==8)) $fatal(1,"wrong health verdict %d",i);
            tick();
            if (valid || ok || test_req) $fatal(1,"reused diagnostic");
        end
        $display("PASS: independent diagnostic binding, rejection, expiry and success");
        $finish;
    end
endmodule
`default_nettype wire
