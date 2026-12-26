// SPDX-License-Identifier: Apache-2.0
// The service here only echoes synthetic public test patterns.
`default_nettype none
`timescale 1ns/1ps
module tb_crypto_mailbox;
    logic clk=0, rst_n=0, access_ok=1, abort_req=0;
    logic sel=0, en=0, wr=0, cmd_ready=0, take=0, give=0, finish=0, fail=0, clean=1;
    logic [2:0] prot=1;
    logic [3:0] be=0;
    logic [7:0] addr=0;
    logic [31:0] wd=0, result=0;
    wire ready, err, irq, cmd_valid, input_valid, result_ready, wipe;
    wire [31:0] rd, word_out;
    wire [6:0] cmd;
    always #5 clk=!clk;
    quarc_crypto_mailbox dut (
        .clk_i(clk), .rst_ni(rst_n), .access_i(access_ok), .abort_i(abort_req),
        .psel_i(sel), .penable_i(en), .pwrite_i(wr), .paddr_i(addr), .pprot_i(prot),
        .pstrb_i(be), .pwdata_i(wd), .pready_o(ready), .pslverr_o(err),
        .prdata_o(rd), .irq_o(irq), .cmd_valid_o(cmd_valid), .cmd_ready_i(cmd_ready),
        .cmd_o(cmd), .input_valid_o(input_valid), .input_ready_i(take),
        .input_data_o(word_out), .result_valid_i(give), .result_ready_o(result_ready),
        .result_data_i(result), .complete_i(finish), .failed_i(fail),
        .wipe_req_o(wipe), .wipe_done_i(clean)
    );
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic apb(input logic write_req, input logic [7:0] offset,
                       input logic [31:0] value, input logic reject);
        sel=1; wr=write_req; addr=offset; wd=write_req ? value : 0; be=write_req ? 15 : 0;
        tick(); en=1; #1;
        if (ready !== 1 || err !== reject || rd !== ((write_req || reject) ? 0 : value))
            $fatal(1,"APB offset=%h value=%h data=%h error=%b",offset,value,rd,err);
        tick(); sel=0; en=0;
    endtask
    task automatic cleanup;
        repeat(2) begin
            tick();
            if (!wipe || irq) $fatal(1,"stale wipe acknowledgement");
        end
        clean=0; tick(); clean=1; tick();
        if (wipe) $fatal(1,"cleanup stalled");
    endtask
    task automatic submit(input logic [6:0] code);
        apb(1,0,{25'b0,code},0);
        apb(1,0,{25'b0,code},1);
        repeat(2) begin
            if (cmd_valid !== 1 || cmd !== code) $fatal(1,"dispatch stall");
            tick();
        end
        cmd_ready=1; tick(); cmd_ready=0;
        if (cmd_valid || cmd != 0) $fatal(1,"duplicate command");
    endtask
    task automatic transaction(input logic [6:0] code, input integer inputs, outputs);
        for (int i=0;i<inputs;i++) apb(1,16,32'ha0000000+i,0);
        apb(0,4,(inputs<<4)|1,0);
        if (inputs==296) apb(1,16,0,1);
        submit(code);
        for (int i=0;i<inputs;i++) begin
            if (i%13==0) repeat(3) tick();
            if (!input_valid || word_out !== 32'ha0000000+i) $fatal(1,"input %d",i);
            take=1; tick(); take=0;
        end
        if (input_valid || word_out != 0) $fatal(1,"input overflow");
        for (int i=0;i<outputs;i++) begin
            if (!result_ready) $fatal(1,"unexpected backpressure");
            give=1; result=32'hc0000000+i; tick(); give=0;
        end
        if (result_ready) $fatal(1,"output overflow");
        finish=1; tick(); finish=0;
        apb(0,20,0,1);
        cleanup();
        if (!irq) $fatal(1,"missing completion");
        apb(0,4,(outputs<<16)|(outputs!=0 ? 10 : 2),0);
        for (int i=0;i<outputs;i++) apb(0,20,32'hc0000000+i,0);
        apb(0,20,0,1);
        apb(1,12,1,0);
        if (irq) $fatal(1,"interrupt clear");
    endtask
    initial begin
        tick(); rst_n=1; cleanup();
        apb(0,4,1,0);
        apb(1,8,1,0);
        apb(0,8,1,0);
        apb(1,0,2,1); apb(1,0,17,1); apb(1,0,5,1);
        apb(1,0,32'h80000012,1); apb(1,0,4,1);
        apb(0,0,0,1); apb(1,17,0,1); apb(0,252,0,1);
        prot=3; apb(1,16,1,1); prot=1;
        sel=1; wr=1; addr=16; be=3; tick(); en=1; #1;
        if (!err) $fatal(1,"partial upload");
        tick(); en=0; be=15; tick(); wd=8; en=1; #1;
        if (!err) $fatal(1,"changed access");
        tick(); sel=0; en=0;
        transaction(7'h12,0,296);
        transaction(7'h05,296,272);
        transaction(7'h71,272,0);
        // Truncated service response and explicit service failure.
        submit(7'h22); give=1; tick(); give=0; finish=1; tick(); finish=0;
        cleanup(); apb(0,4,6,0); apb(0,20,0,1); apb(1,12,1,0);
        submit(7'h22); fail=1; tick(); fail=0; cleanup();
        apb(0,4,6,0); apb(1,12,1,0);
        // No result may appear before all output words have arrived and
        // the service must not send a word beyond the declared length.
        submit(7'h22);
        give=1; repeat(297) tick(); give=0;
        cleanup(); apb(0,4,6,0); apb(0,20,0,1); apb(1,12,1,0);
        // Completion during APB setup must not expose stale prefetched data.
        submit(7'h12); give=1; repeat(296) tick(); give=0;
        finish=1; tick(); finish=0; clean=0; tick();
        clean=1; sel=1; wr=0; addr=20; be=0; tick(); en=1; #1;
        if (err !== 1 || rd !== 0) $fatal(1,"early download");
        tick(); en=0; sel=0; apb(0,4,(296<<16)|10,0);
        addr=20; sel=1; tick(); en=1; access_ok=0; #1;
        if (rd !== 0 || !err || irq) $fatal(1,"revoked read");
        tick(); sel=0; en=0; access_ok=1; cleanup();
        apb(0,20,0,1);
        // Loss of trust immediately blocks both interfaces and flushes state.
        submit(7'h22); access_ok=0; #1;
        if (result_ready || irq || !wipe) $fatal(1,"authority loss");
        apb(0,4,0,1); access_ok=1; cleanup(); apb(0,8,0,0);
        apb(1,16,7,0); abort_req=1; tick(); abort_req=0; cleanup();
        apb(0,4,1,0);
        $display("PASS: Crypto APB4 mailbox, all three frame sizes, denial, wipe and IRQ");
        $finish;
    end
    initial #200000 $fatal(1,"timeout");
endmodule
`default_nettype wire
