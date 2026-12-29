// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_policy_otp;
    logic clk=0, por=0, live=1, access_ok=1, permit=1;
    logic start=0, wr=0, available=1, reply=0, bad=0;
    logic [1:0] slot=1;
    localparam logic [63:0] Record = {~32'd9,32'd9};
    logic [63:0] data=Record, sensed=0;
    wire quiet, done, error, launch, burn;
    wire [63:0] result, payload;
    wire [1:0] addr;
    integer burns=0;
    always #5 clk=!clk;
    quarc_policy_otp #(.SlotBits(2),.TimeoutBits(4)) dut (
        .clk_i(clk),.por_ni(por),.client_live_i(live),.access_i(access_ok),.program_i(permit),
        .start_i(start),.write_i(wr),.slot_i(slot),.data_i(data),
        .quiet_o(quiet),.done_o(done),.error_o(error),.data_o(result),
        .macro_start_o(launch),.macro_write_o(burn),.macro_slot_o(addr),.macro_data_o(payload),
        .macro_quiet_i(available),.macro_done_i(reply),.macro_error_i(bad),.macro_data_i(sensed)
    );
    always @(posedge clk) begin
        if (!done && result !== 0) $fatal(1,"unqualified data");
        if (burn) begin
            if (!launch || !permit || !live || !access_ok || addr!=1 || payload!==Record)
                $fatal(1,"invalid burn");
            burns <= burns+1;
        end
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic reset;
        por=0; live=1; permit=1; access_ok=1; slot=1; data=Record;
        available=1; reply=0; bad=0; tick(); por=1; tick();
        if (!quiet) $fatal(1,"drain");
    endtask
    task automatic request(input logic write_req);
        wr=write_req; start=1; tick(); start=0; #1;
    endtask
    task automatic accept_cmd(input logic write_cmd);
        if (!launch || burn!==write_cmd || addr!==1) $fatal(1,"macro command");
        tick(); available=0; repeat(2) tick();
        if (done || quiet || launch) $fatal(1,"premature reply");
    endtask
    task automatic respond(input logic [63:0] value);
        sensed=value; reply=1; tick(); reply=0; available=1; #1;
    endtask
    task automatic failed;
        if (!error || done || launch || quiet) $fatal(1,"expected failure");
        tick(); live=0; tick(); live=1; permit=1; access_ok=1; bad=0; tick();
        if (!error || done || launch || quiet) $fatal(1,"cleared by client");
    endtask
    initial begin
        reset(); slot=0; request(1); failed();
        reset(); data=0; request(1); failed();
        reset(); data=Record ^ 1; request(1); failed();
        reset(); permit=0; request(1); failed();
        reset(); request(1); accept_cmd(0); respond(1); failed();
        reset(); request(1); accept_cmd(0); respond(0); permit=0; #1; failed();
        reset(); request(1); accept_cmd(0); respond(0); live=0; #1;
        if (launch || done) $fatal(1,"cancelled burn");
        tick(); live=1; tick();
        if (!quiet || burns) $fatal(1,"early programming");
        reset(); request(1); slot=2; data=0;
        accept_cmd(0); respond(0); accept_cmd(1); respond(0);
        accept_cmd(0); respond(Record);
        if (!done || result!==Record || burns!=1) $fatal(1,"missing verified write");
        tick(); if (!quiet || done) $fatal(1,"reply width");
        reset(); request(1); accept_cmd(0); respond(0); accept_cmd(1); respond(Record);
        accept_cmd(0); respond(Record ^ 1); failed();
        // An accepted burn can finish after a client reset. Drain its reply.
        reset(); request(1); accept_cmd(0); respond(0); accept_cmd(1);
        live=0; tick(); live=1; tick();
        if (quiet || done || launch) $fatal(1,"old operation still in flight");
        respond(Record);
        if (done || quiet) $fatal(1,"stale reply");
        tick(); request(0); accept_cmd(0); respond(Record);
        if (!done || result!==Record || burns!=3) $fatal(1,"fresh read");
        reset(); request(0); accept_cmd(0); repeat(16) tick(); failed();
        reset(); available=0; repeat(18) tick(); failed();
        reset(); request(0); access_ok=0; #1; failed();
        reset(); request(0); bad=1; #1; failed();
        reset(); reply=1; #1; failed();
        $display("PASS: OTP blank check, permissions, readback, reset drain and timeout");
        $finish;
    end
endmodule
`default_nettype wire
