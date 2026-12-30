// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_quarc_crypto;
    logic clk=0, rst_n=0, access_ok=0, abort_req=0, fault=0, stalled=0;
    logic [1:0] lifecycle=0;
    logic [7:0] mask=3, addr=0;
    logic sel=0, en=0, wr=0;
    logic [31:0] wd=0, entropy=370;
    logic [31:0] expected[0:871];
    wire ready, err, irq, timeout_fault, take, valid;
    wire [31:0] rd;
    wire [255:0] s0, s1;
    wire [255:0] secret=s0^s1;
    integer starts=0;
    always #1 clk=!clk;
    quarc_crypto dut (
        .clk_i(clk), .rst_ni(rst_n), .access_i(access_ok), .abort_i(abort_req),
        .idle_o(), .slot_valid_o(), .slot_mask_i(mask), .lifecycle_i(lifecycle), .timeout_o(timeout_fault),
        .psel_i(sel), .penable_i(en), .pwrite_i(wr), .paddr_i(addr), .pprot_i(3'b001),
        .pstrb_i(wr ? 4'hf : 4'h0), .pwdata_i(wd), .pready_o(ready),
        .pslverr_o(err), .irq_o(irq), .prdata_o(rd),
        .entropy_valid_i(!stalled), .entropy_fail_i(fault), .entropy_word_i(entropy),
        .entropy_ready_o(take), .session_valid_o(valid), .session0_o(s0), .session1_o(s1)
    );
    always @(posedge clk) begin
        if (take && !stalled) entropy <= entropy + 1;
        if (dut.kem.start) starts <= starts + 1;
        if (irq && !dut.idle) $fatal(1,"early report");
        if (!valid && (s0!==0 || s1!==0)) $fatal(1,"inactive shares");
        if (timeout_fault && !stalled) $fatal(1,"unexpected timeout");
    end
    task automatic apb(input logic write_req, input logic [7:0] offset,
                       input logic [31:0] value, input logic reject=0);
        sel=1; wr=write_req; addr=offset; wd=write_req ? value : 0;
        @(negedge clk); en=1; #1;
        if (ready !== 1 || err !== reject || rd !== ((write_req || reject) ? 0 : value))
            $fatal(1,"APB offset=%h value=%h data=%h error=%b",offset,value,rd,err);
        @(negedge clk); sel=0; en=0;
    endtask
    task automatic arm;
        wait(dut.live && !dut.wipe);
        @(negedge clk);
        apb(0,4,1);
        apb(1,8,1);
    endtask
    task automatic report(input integer status);
        wait(irq);
        @(negedge clk);
        apb(0,4,status);
        if (!status[3]) apb(0,20,0,1);
    endtask
    task automatic session(input integer offset);
        if (!valid) $fatal(1,"missing private session");
        for (int i=0;i<8;i++)
            if (secret[i*32+:32] !== expected[offset+i]) $fatal(1,"session mismatch");
    endtask
    task automatic isolated;
        #0.1;
        if (take || valid || s0!==0 || s1!==0 || irq || rd!==0) $fatal(1,"visible after revoke");
    endtask
    initial begin
        $readmemh("kat/kem_private.mem",expected);
        repeat (4) @(negedge clk);
        rst_n=1;
        apb(0,4,0,1);
        access_ok=1;
        arm();
        apb(1,0,'h22); report(6); apb(1,12,1);
        if (starts!=0) $fatal(1,"wrong slot started");
        apb(1,0,'h12); report((296<<16)|10);
        for (int i=0;i<296;i++) apb(0,20,expected[i]);
        apb(1,12,1);
        apb(1,0,'h12); report(6); apb(1,12,1);
        lifecycle=1; isolated(); arm();
        lifecycle=2; isolated(); arm();
        for (int run=0;run<3;run++) begin
            for (int i=0;i<272;i++)
                apb(1,16,expected[296+i] ^ ((run==1 && i==0) ? 1 :
                                           (run==2 && i==271) ? 'h1000000 : 0));
            apb(1,0,'h11); report(2); session(568+run*8); apb(1,12,1);
        end
        for (int i=0;i<296;i++) apb(1,16,expected[i]);
        apb(1,0,5); report((272<<16)|10); session(864);
        for (int i=0;i<272;i++) apb(0,20,expected[592+i]);
        apb(1,12,1);
        for (int i=0;i<272;i++) apb(1,16,expected[592+i]);
        apb(1,0,'h11); report(2); session(864);
        if (starts!=6) $fatal(1,"unexpected KEM start count");
        mask=7; isolated(); arm();
        for (int i=0;i<272;i++) apb(1,16,expected[296+i]);
        apb(1,0,'h11); report(6); // previous owner's key must be gone
        apb(1,0,'h12,1); // report must be acknowledged first
        apb(1,12,1);
        apb(1,0,'h12); report(6);
        lifecycle=0; isolated(); arm();
        for (int i=0;i<296;i++) apb(1,16,expected[i]);
        apb(1,0,5); report(6);
        if (starts!=6) $fatal(1,"policy denial started engine");
        apb(1,12,1);
        apb(1,0,'h12); wait(dut.kem.start); repeat (12) @(negedge clk);
        abort_req=1; isolated(); @(negedge clk); abort_req=0; arm();
        apb(1,0,'h12); wait(dut.kem.start); @(negedge clk);
        fault=1; isolated(); @(negedge clk); fault=0; arm();
        apb(1,0,'h12); wait(dut.kem.start); @(negedge clk);
        access_ok=0; isolated(); @(negedge clk); access_ok=1; arm();
        lifecycle=3; isolated(); apb(0,4,0,1);
        lifecycle=1; arm();
        stalled=1; apb(1,0,'h12); wait(timeout_fault); isolated();
        repeat (10) @(negedge clk);
        if (!timeout_fault) $fatal(1,"timeout not sticky");
        access_ok=0; @(negedge clk); stalled=0; access_ok=1; arm();
        $display("PASS CPU-independent APB ML-KEM vectors, isolation, lifecycle, abort and timeout");
        $finish;
    end
    initial begin
        repeat (10000000) @(posedge clk);
        $fatal(1,"test deadline");
    end
endmodule
`default_nettype wire
