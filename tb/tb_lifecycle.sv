`timescale 1ns/1ps
`default_nettype none
module tb_lifecycle;
    wire via_lock, direct;
    lifecycle_case #(.DirectRma(0)) through_locked (.done(via_lock));
    lifecycle_case #(.DirectRma(1)) from_provisioned (.done(direct));
    initial begin
        wait(via_lock && direct);
        $display("PASS: lifecycle permissions, transitions, reset and RMA wipe");
        $finish;
    end
    initial #5000 $fatal(1,"TIMEOUT");
endmodule

module lifecycle_case #(parameter bit DirectRma=0) (output logic done);
    logic clk=0, rst_n=0, bus_req=0, bus_we=0, transition=0, authorized=0;
    logic clients_idle=1, root_valid=0, slot_valid=0, wipe_done=0;
    logic [1:0] target=0;
    logic [7:0] command=0, bus_addr=0;
    wire [31:0] bus_rdata;
    wire bus_ack, bus_err, allowed, transition_done, transition_err, wipe_req, fault;
    wire [1:0] state;
    wire advance_req;
    lifecycle dut (.cold_n(1'b1),.restore(1'b0),.restored_state(2'b0),.advance(advance_req),.*);
    always #5 clk = !clk;

    task automatic permissions(input logic [1:0] expected_state);
        logic [255:0] mask;
        begin
            mask = 0;
            mask[8'h01] = 1;
            mask[8'h40] = 1;
            if (expected_state < 3) begin
                mask[8'h02] = 1;
                mask[8'h22] = 1;
                mask[8'h70] = 1;
                mask[8'h80] = 1;
            end
            if (expected_state < 2) begin
                mask[8'h10] = 1;
                mask[8'h20] = 1;
                mask[8'h30] = 1;
                mask[8'h60] = 1;
            end
            if (expected_state == 1 || expected_state == 2) begin
                mask[8'h11] = 1;
                mask[8'h12] = 1;
                mask[8'h21] = 1;
            end
            mask[8'h50] = expected_state != 0;
            for (int i=0; i<256; i++) begin
                command = i[7:0];
                #1;
                if (state !== expected_state || allowed !== mask[i])
                    $fatal(1,"FAIL: state %d command %h",state,command);
            end
            @(negedge clk);
        end
    endtask
    task automatic advance(input logic [1:0] dest, input logic success);
        logic [1:0] prior;
        begin
            prior=state;
            command=1;
            target=dest;
            transition=1;
            #1;
            if (allowed !== 0) $fatal(1,"FAIL: concurrent dispatch");
            @(negedge clk);
            transition=0;
            if (transition_done !== success || transition_err !== !success ||
                state !== (success ? dest : prior)) $fatal(1,"FAIL: transition %d -> %d",prior,dest);
        end
    endtask
    task automatic warm_reset(input logic [1:0] expected_state);
        begin
            rst_n=0;
            repeat (2) @(negedge clk);
            if (allowed !== 0 || state !== expected_state) $fatal(1,"FAIL: reset");
            rst_n=1;
        end
    endtask
    initial begin
        done=0;
        warm_reset(0);
        permissions(0);
        authorized=1;
        advance(1,0);
        root_valid=1; advance(1,0);
        root_valid=0; slot_valid=1; advance(1,0);
        root_valid=1; authorized=0; advance(1,0);
        authorized=1; clients_idle=0; advance(1,0);
        clients_idle=1;
        advance(0,0); advance(2,0); advance(3,0);
        advance(1,1);
        permissions(1);
        advance(0,0); advance(1,0);
        if (!DirectRma) begin
            advance(2,1);
            warm_reset(2);
            permissions(2);
            advance(0,0); advance(1,0); advance(2,0);
            bus_req=1; bus_we=1;
            @(negedge clk);
            if ({bus_ack,bus_err,state} !== 4'b1110) $fatal(1,"FAIL: MMIO write");
            bus_we=0;
            @(negedge clk);
            if (bus_err !== 0 || bus_rdata !== 2) $fatal(1,"FAIL: MMIO read");
            bus_req=0;
        end
        wipe_done=1;
        advance(3,1);
        repeat (3) @(negedge clk);
        if (wipe_req !== 1) $fatal(1,"FAIL: stale wipe acknowledgement");
        wipe_done=0;
        permissions(3);
        if (wipe_req !== 1) $fatal(1,"FAIL: missing wipe");
        wipe_done=1;
        @(negedge clk);
        if (wipe_req !== 0) $fatal(1,"FAIL: wipe completion");
        warm_reset(3);
        if (wipe_req !== 1) $fatal(1,"FAIL: warm reset skipped wipe");
        for (int j=0; j<4; j++) advance(j[1:0],0);
        if (fault !== 0) $fatal(1,"FAIL: unexpected fault");
        force dut.code = 8'hab;
        #1;
        if ({fault,allowed,wipe_req} !== 3'b101) $fatal(1,"FAIL: invalid code");
        @(negedge clk);
        // The fault stays although the code is valid again.
        force dut.code = 8'haa;
        #1;
        release dut.code;
        warm_reset(3);
        if ({fault,allowed,wipe_req} !== 3'b101) $fatal(1,"FAIL: fault not retained");
        done=1;
    end
endmodule
`default_nettype wire
