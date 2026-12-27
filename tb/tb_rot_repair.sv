// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_rot_repair;
    logic clk=0, cold=0, rst=1, abort_req=0;
    logic request=0, grant=1, protected_source=1, healthy=1;
    logic [1:0] source=2;
    logic [31:0] attempt=2, tag=2, addr=0, word_in=3;
    logic req=0, wr=0, ack=0, published=0;
    wire [31:0] word_out, next_id;
    wire session, flush, install, done, fault;
    always #5 clk=!clk;
    quarc_rot_repair #(.TimeoutBits(3)) dut (
        .clk_i(clk), .cold_ni(cold), .rst_ni(rst), .abort_i(abort_req),
        .request_i(request), .grant_i(grant), .protected_i(protected_source),
        .healthy_i(healthy), .source_i(source), .attempt_i(attempt), .request_attempt_i(tag),
        .slot_req_i(req), .slot_write_i(wr), .slot_done_i(ack), .published_i(published),
        .slot_addr_i(addr), .slot_rdata_i(word_in), .slot_rdata_o(word_out),
        .next_attempt_o(next_id), .session_o(session), .flush_o(flush),
        .install_o(install), .done_o(done), .fault_o(fault)
    );
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic reset;
        cold=0; rst=1; abort_req=0; request=0; grant=1; protected_source=1;
        healthy=1; source=2; attempt=2; tag=2; req=0; wr=0; ack=0;
        published=0; addr=0; word_in=3;
        tick(); cold=1; #1;
        if (session || flush || install || done || fault || word_out!=3) $fatal(1,"idle");
    endtask
    task automatic stopped;
        repeat (3) begin
            #1;
            if (!fault || !flush || install || done || next_id!=0 || word_in!=word_out)
                $fatal(1,"repair isolation");
            tick();
        end
    endtask
    task automatic reject;
        request=1; tick(); request=0; stopped();
    endtask
    task automatic launch;
        reset(); request=1; tick(); request=0;
        if (!session || !flush || install || fault) $fatal(1,"drain");
        tick();
        if (!install || next_id!=3 || word_out!=3) $fatal(1,"install");
    endtask
    initial begin
        reset(); healthy=0; reject();
        reset(); source=1; reject();
        reset(); grant=0; reject();
        reset(); protected_source=0; reject();
        reset(); tag=1; reject();
        reset(); tag=0; attempt=0; reject();
        reset(); tag='1; attempt='1; reject();
        launch(); req=1; #1;
        if (word_out!=1) $fatal(1,"repair target");
        word_in=2; #1;
        if (word_out!=2) $fatal(1,"valid selector changed");
        word_in=3; ack=1; tick(); ack=0; #1;
        if (word_out!=3) $fatal(1,"masked failed readback");
        req=0; published=1; tick(); published=0;
        if (!done || install || fault) $fatal(1,"publication");
        request=1; stopped();
        launch(); grant=0; stopped();
        launch(); protected_source=0; stopped();
        launch(); abort_req=1; stopped();
        launch(); rst=0; stopped();
        launch(); req=1; ack=1; wr=1; tick(); stopped();
        launch(); req=1; ack=1; addr=1; tick(); stopped();
        launch(); repeat (7) tick(); stopped();
        $display("PASS: repair authorization, one-time selector override, revocation and timeout");
        $finish;
    end
endmodule
`default_nettype wire
