// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns/1ps
module tb_rot_provision;
    logic clk=0, rst_n=0, abort_req=0, grant=1, isolated=1, eligible=1, start=0;
    logic valid=0, err=0, sealed=0, ack=0, drop=0, torn=0;
    logic [255:0] primary=7, backup=11, a=0, b=0;
    logic [1:0] retired=0;
    wire [2:0] op;
    wire [255:0] data_out;
    wire ready, done, fault;
    logic run=0, cold_n=0;
    wire req, trust, allow_a, allow_b, reader_fault;
    always #5 clk=!clk;
    quarc_rot_provision dut (
        .clk_i(clk), .rst_ni(rst_n), .abort_i(abort_req),
        .factory_grant_i(grant), .isolated_i(isolated), .prerequisites_ok_i(eligible),
        .start_i(start), .primary_i(primary), .backup_i(backup),
        .sense_valid_i(valid), .sense_error_i(err), .sealed_i(sealed),
        .primary_read_i(a), .backup_read_i(b), .revoked_i(retired),
        .program_ack_i(ack), .program_o(op), .data_o(data_out),
        .ready_o(ready), .done_o(done), .fault_o(fault)
    );
    quarc_rot_anchors reader (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(run), .abort_i(1'b0),
        .sense_req_o(req), .sense_valid_i(req), .sense_error_i(err),
        .sealed_i(sealed), .primary_i(a), .backup_i(b), .revoked_i(retired),
        .signer_i(primary), .recovery_signer_i(backup),
        .trust_valid_o(trust), .key_allowed_o(allow_a),
        .recovery_key_allowed_o(allow_b), .fault_o(reader_fault)
    );
    // Irreversible simulated cells. Hold old data until the acknowledgement.
    always @(posedge clk) begin
        if (|op) begin
            if (sealed || !isolated || run || !grant || !eligible || err || !valid ||
                !rst_n || abort_req || retired != 0) $fatal(1,"unauthorized write");
            if (ack && !drop) case (op)
                1: a <= a | (torn ? (data_out & 1) : data_out);
                2: b <= b | data_out;
                4: sealed <= 1;
                default: $fatal(1,"overlap");
            endcase
        end
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic reset_job;
        rst_n=0; tick(); rst_n=1; valid=1; repeat(2) tick();
        if (ready || |op) $fatal(1,"stale snapshot");
        valid=0; tick(); valid=1; tick();
    endtask
    task automatic launch;
        reset_job(); start=1; tick(); start=0; #1;
    endtask
    task automatic denied;
        tick();
        if ({fault,done,op} !== 5'b10000) $fatal(1,"expected denial");
    endtask
    task automatic program_field(input logic [2:0] expected);
        repeat(3) begin
            if (op !== expected || done || fault) $fatal(1,"write %d missing",expected);
            tick();
        end
        ack=1; tick(); ack=0;
        if (op !== 0 || done) $fatal(1,"missing readback cycle");
        tick();
    endtask
    initial begin
        tick(); cold_n=1;
        grant=0; launch(); denied(); grant=1;
        eligible=0; launch(); denied(); eligible=1;
        retired=1; launch(); denied(); retired=0;
        backup=7; launch(); denied(); backup=11;
        primary=0; launch(); denied(); primary=7;
        launch(); grant=0; denied(); grant=1;
        launch(); valid=0; denied(); valid=1;
        launch(); isolated=0; denied(); isolated=1;
        launch(); backup=13; denied(); backup=11;
        launch(); err=1; denied(); err=0;
        launch(); abort_req=1; tick(); abort_req=0;
        if (|op || done || sealed) $fatal(1,"abort");
        launch(); drop=1; program_field(1); drop=0; denied();
        launch(); ack=1; tick(); tick(); ack=0; denied();
        if (a !== primary || b !== 0 || sealed) $fatal(1,"stretched ack");
        primary=6; launch(); denied(); primary=7;
        launch(); program_field(2);
        // Interrupt before sealing. Neither identity may be programmed twice.
        launch(); drop=1; program_field(4); drop=0; denied();
        launch(); program_field(4);
        if (!done || !sealed || fault) $fatal(1,"seal");
        tick(); if (done || ready) $fatal(1,"repeat");
        launch(); denied();
        rst_n=0; grant=0; isolated=0; run=1; repeat(4) tick();
        if ({trust,allow_a,allow_b,reader_fault} !== 4'b1110) $fatal(1,"reader handoff");
        // Fresh simulated part with a torn primary word.
        run=0; cold_n=0; tick(); cold_n=1;
        a=0; b=0; sealed=0; grant=1; isolated=1;
        launch(); torn=1; program_field(1); torn=0; denied();
        launch(); denied();
        if (a !== 1 || b !== 0 || sealed) $fatal(1,"torn identity");
        // Uninterrupted factory job on a blank simulated part.
        a=0;
        launch(); program_field(1); program_field(2); program_field(4);
        if ({done,sealed,a,b} !== {2'b11,primary,backup}) $fatal(1,"blank part");
        $display("PASS: factory isolation, interrupted writes, exact resume, seal and reader handoff");
        $finish;
    end
    initial #10000 $fatal(1,"timeout");
endmodule
`default_nettype wire
