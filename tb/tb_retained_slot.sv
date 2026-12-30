`timescale 1ns/1ps
`default_nettype none
module tb_retained_slot;
    localparam integer Pairs = 544;
    logic clk_i = 0, cold_ni = 0, rst_ni = 0, wipe_i = 0;
    logic req_i = 0, grant_i = 1, in_valid_i = 0, publish_i = 0;
    logic abort_i = 0, out_ready_i = 0;
    logic [1:0] op_i = 0;
    logic [31:0] owner_i = 17, epoch_i = 0, in0_i = 0, in1_i = 0;
    wire storage_fault, ready_o, valid_o, wipe_done_o, in_ready_o, staged_o, out_valid_o;
    wire done_o, error_o;
    wire [31:0] out0_o, out1_o, epoch_o;
    quarc_retained_slot dut (.*);
    always #5 clk_i = !clk_i;
    initial #1000000 $fatal(1, "TIMEOUT");

    task automatic tick;
        @(negedge clk_i);
        if (!out_valid_o && {out0_o,out1_o} !== 0) $fatal(1, "unmasked data");
    endtask
    task automatic idle;
        while (ready_o !== 1) tick();
    endtask
    task automatic request(input logic [1:0] op, input logic deny);
        idle();
        req_i = 1;
        op_i = op;
        tick();
        req_i = 0;
        if (error_o !== deny) $fatal(1, "operation %d denial", op);
    endtask
    task automatic stage(input integer base, input integer count);
        request(1,0);
        for (integer i=0; i<count; i++) begin
            if (i%31 == 0) tick();
            in_valid_i = 1;
            in0_i = base + i;
            in1_i = base + 2*i + 1;
            if (in_ready_o !== 1) $fatal(1, "receive");
            tick();
            in_valid_i = 0;
        end
        if (staged_o !== (count == Pairs)) $fatal(1, "stage length");
    endtask
    task automatic publish;
        publish_i = 1;
        tick();
        publish_i = 0;
        if (done_o !== 1 || epoch_o !== epoch_i+1) $fatal(1, "publish");
        epoch_i = epoch_o;
    endtask
    task automatic warm;
        rst_ni = 0;
        tick();
        rst_ni = 1;
        tick();
        idle();
        if (epoch_o !== epoch_i) $fatal(1, "epoch changed");
    endtask
    task automatic readback(input integer base);
        request(0,0);
        for (integer i=0; i<Pairs; i++) begin
            tick();
            if (i%17 == 0) repeat (3) tick();
            if (out_valid_o !== 1 || out0_o !== base+i || out1_o !== base+2*i+1)
                $fatal(1, "readback %d", i);
            out_ready_i = 1;
            tick();
            out_ready_i = 0;
        end
        if (done_o !== 1) $fatal(1, "restore completion");
    endtask
    task automatic clean(input integer start, input integer stop);
        for (integer i=start; i<stop; i++)
            if ({dut.share0.mem[i],dut.share1.mem[i]} !== 64'b0)
                $fatal(1, "scrub %d", i);
    endtask

    task automatic failed_wipe(input logic final_copy);
        cold_ni = 0;
        tick();
        cold_ni = 1;
        wipe_i = 1;
        // Cold reset selects bank 1 first. Check the first response
        // and the very last response of the two-copy sweep separately.
        dut.share0.mem[0] = 1;
        repeat (Pairs) tick();
        if (final_copy) begin
            repeat (2*Pairs+1) tick();
            dut.share0.mem[Pairs-1] = 32'h80000000;
            dut.share1.mem[Pairs-1] = 32'h80000000;
            repeat (Pairs) tick();
            if (storage_fault || wipe_done_o) $fatal(1,"premature final response");
            tick();
        end else begin
            dut.share1.mem[Pairs] = 1;
            repeat (2) tick();
            if (!storage_fault) $fatal(1,"first response");
            repeat (3*Pairs) tick();
            clean(0,Pairs);
        end
        if (!storage_fault || wipe_done_o || ready_o || valid_o) $fatal(1,"failed wipe");
        rst_ni = 0;
        tick();
        rst_ni = 1;
        repeat (4*Pairs+3) tick();
        clean(0,2*Pairs);
        if (!storage_fault || wipe_done_o) $fatal(1,"warm reset cleared fault");
        wipe_i = 0;
        tick();
        if (ready_o || valid_o || out_valid_o) $fatal(1,"failed slot released");
    endtask

    initial begin
        tick();
        cold_ni = 1;
        rst_ni = 1;
        tick();
        idle();
        clean(0,2*Pairs);
        request(0,1);
        request(3,1);
        stage(100,Pairs);
        publish();
        warm();
        readback(100);
        owner_i = 18;
        request(0,1);
        request(1,1);
        request(2,1);
        owner_i = 17;
        stage(200,10);
        owner_i = 18;
        in_valid_i = 1;
        #1;
        if (in_ready_o !== 0) $fatal(1, "owner changed");
        tick();
        if (error_o !== 1) $fatal(1, "owner change accepted");
        owner_i = 17;
        in_valid_i = 0;
        idle();
        clean(0,Pairs);
        readback(100);
        stage(200,Pairs-1);
        warm();
        clean(0,Pairs);
        readback(100);
        stage(200,Pairs);
        warm();
        readback(100);
        stage(200,Pairs);
        abort_i = 1;
        publish_i = 1;
        tick();
        abort_i = 0;
        publish_i = 0;
        if (error_o !== 1 || done_o !== 0) $fatal(1, "abort");
        readback(100);
        stage(300,Pairs);
        publish();
        repeat (20) tick();
        warm();
        clean(Pairs,2*Pairs);
        epoch_i = 1;
        request(0,1);
        request(2,1);
        epoch_i = 2;
        readback(300);
        request(0,0);
        tick();
        grant_i = 0;
        #1;
        if ({out_valid_o,out0_o,out1_o} !== 65'b0) $fatal(1, "revocation");
        tick();
        if (error_o !== 1) $fatal(1, "lost grant");
        grant_i = 1;
        readback(300);
        request(2,0);
        if (done_o !== 1 || epoch_o !== 3) $fatal(1, "retire");
        epoch_i = 3;
        warm();
        clean(0,2*Pairs);
        request(0,1);
        owner_i = 42;
        stage(400,Pairs);
        publish();
        stage(500,100);
        wipe_i = 1;
        tick();
        repeat (40) tick();
        rst_ni = 0;
        tick();
        rst_ni = 1;
        for (integer i=0; i<4*Pairs+2; i++) begin
            if (wipe_done_o !== 0 || ready_o !== 0) $fatal(1, "early wipe ack");
            tick();
        end
        if (wipe_done_o !== 1 || epoch_o !== 5) $fatal(1, "wipe ack");
        clean(0,2*Pairs);
        wipe_i = 0;
        epoch_i = 5;
        request(0,1);
        stage(600,Pairs);
        publish();
        cold_ni = 0;
        tick();
        cold_ni = 1;
        tick();
        idle();
        if (valid_o !== 0 || epoch_o !== 0) $fatal(1, "cold reset");
        clean(0,2*Pairs);
        failed_wipe(0);
        failed_wipe(1);
        cold_ni = 0;
        tick();
        cold_ni = 1;
        idle();
        if (storage_fault || valid_o) $fatal(1,"cold recovery");
        $display("PASS retained ML-KEM slot and verified wipe");
        $finish;
    end
endmodule
`default_nettype wire
