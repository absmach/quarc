// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_rot_slots;
    logic clk=0, cold=0, start=0, install=0, grant=1, publish=0, confirmed=0;
    logic [1:0] identity=0;
    logic [31:0] mem[0:10], count=4, sent=0, offset=0;
    logic stall=0, drop=0, read_en=0, early=0;
    wire ready, fault, active, take, load, push, last, accept, locked, bad;
    wire req, wr, staged, published, response;
    wire [31:0] addr, wd, words, data, result;
    wire [1:0] source;
    wire done=req && !stall;
    always #5 clk=!clk;
    always @(posedge clk) begin
        stall <= !stall;
        if (take) sent <= sent+1;
        if (done && wr) begin
            if (addr>10 || (addr!=0 && (addr<=5) == (mem[0]==1)))
                $fatal(1,"overwriting preferred slot");
            if (!drop) mem[addr] <= wd;
        end
    end
    quarc_rot_slots #(.AddrBits(2)) dut (
        .clk_i(clk),.cold_ni(cold),.rst_ni(1'b1),.abort_i(1'b0),
        .ready_o(ready),.fault_o(fault),.preferred_o(active),
        .start_i(start),.install_i(install),.grant_i(grant),.words_i(count),
        .valid_i(1'b1),.last_i(early || sent+1==count),.data_i(100+sent),
        .ready_data_o(take),.load_o(load),.push_o(push),.last_o(last),
        .words_o(words),.data_o(data),.source_o(source),
        .load_ready_i(accept),.locked_i(locked),.image_fault_i(bad),
        .staged_o(staged),.published_o(published),.publish_i(publish),
        .confirmed_i(confirmed),.confirmed_source_i(identity),
        .req_o(req),.write_o(wr),.addr_o(addr),.wdata_o(wd),
        .idle_i(1'b1),.done_i(done),.error_i(1'b0),.rdata_i(mem[addr]));
    quarc_rot_image #(.AddrBits(2)) ram (
        .clk_i(clk),.cold_ni(cold),.rst_ni(1'b1),.abort_i(1'b0),
        .start_i(load),.load_grant_i(grant),.words_i(words),.source_i(source),
        .valid_i(push),.last_i(last),.data_i(data),.ready_o(accept),
        .locked_o(locked),.fault_o(bad),.words_o(),.source_o(),
        .rom_enable_i(1'b1),.app_enable_i(1'b0),.read_i(read_en),.fetch_i(1'b0),
        .offset_i(offset),.valid_o(response),.error_o(),.data_o(result));
    task tick;
        @(posedge clk); #1;
    endtask
    task reset;
        cold=0; publish=0; confirmed=0; grant=1; start=0; drop=0; early=0;
        tick(); sent=0; cold=1;
        while (!ready && !fault) tick();
    endtask
    task launch(input logic update);
        reset();
        if (!ready || active!=(mem[0]==2)) $fatal(1,"selector");
        install=update; start=1; tick(); start=0; #1;
    endtask
    task seed_slots(input integer old);
        mem[0]=old+1;
        mem[1+5*old]=2;
        mem[2+5*old]=10;
        mem[3+5*old]=11;
    endtask
    task check_boot(input integer old);
        integer expected;
        launch(0);
        while (!staged && !fault) tick();
        expected=active==old ? 2 : 4;
        if (fault || words!=expected || source!={1'b0,active}) $fatal(1,"boot");
        read_en=1;
        for (integer j=0;j<expected;j++) begin
            offset=j; tick();
            if (!response || result!==(active==old ? 10 : 100)+j) $fatal(1,"data");
        end
        read_en=0;
    endtask
    initial begin
        for (integer old=0;old<2;old++) begin
            for (integer cut=0;cut<=40;cut++) begin
                seed_slots(old);
                launch(1);
                for (integer cycle=0;cycle<cut;cycle++) begin
                    publish=staged;
                    if (staged) begin confirmed=1; identity=source; end
                    tick(); publish=0; #1;
                    if (fault) $fatal(1,"unexpected fault at %d",cycle);
                end
                if (cut==40 && (!published || mem[0]!=2-old)) $fatal(1,"publication");
                if (!confirmed && mem[0]!=old+1) $fatal(1,"early switch");
                check_boot(old);
            end
        end
        mem[0]=3; reset(); if (!fault) $fatal(1,"selector encoding");
        seed_slots(0); count=5; launch(1); if (!fault) $fatal(1,"length");
        count=4; launch(1); early=1;
        repeat(5) tick(); if (!fault) $fatal(1,"framing");
        launch(1); grant=0; tick(); if (!fault || req) $fatal(1,"grant");
        for (integer i=0;i<3;i++) begin
            launch(1);
            while (!staged && !fault) tick();
            if (fault) $fatal(1,"stage");
            confirmed=i!=0; identity=i==1 ? 0 : source;
            drop=i==2; publish=1; tick(); publish=0; repeat(6) tick();
            if (!fault || published || mem[0]!=1) $fatal(1,"invalid publish");
        end
        $display("PASS: A/B installation, 82 reset points, readback and publication faults");
        $finish;
    end
    initial #100000 $fatal(1,"timeout");
endmodule
`default_nettype wire
