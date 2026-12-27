// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_rot_image;
    logic clk=0, cold_n=0, rst_n=0, abort_req=0, start=0, grant=1;
    logic valid=0, last=0, rom=0, app=0, read_req=0, fetch=0;
    logic [31:0] words=0, data=0, offset=0;
    logic [1:0] source=0;
    wire ready, locked, fault, response, error;
    wire [31:0] length, result;
    wire [1:0] loaded_source;
`ifdef QUARC_ROT_STAGING_MACRO
    localparam integer AddrBits=9;
`else
    localparam integer AddrBits=12;
`endif
    localparam integer Words=1<<AddrBits;
    always #20 clk=!clk;
    quarc_rot_image #(.AddrBits(AddrBits)) window (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(rst_n), .abort_i(abort_req),
        .start_i(start), .load_grant_i(grant), .words_i(words), .source_i(source),
        .valid_i(valid), .last_i(last), .data_i(data), .ready_o(ready),
        .locked_o(locked), .fault_o(fault), .words_o(length), .source_o(loaded_source),
        .rom_enable_i(rom), .app_enable_i(app), .read_i(read_req), .fetch_i(fetch),
        .offset_i(offset), .valid_o(response), .error_o(error), .data_o(result)
    );
    task automatic tick;
        @(negedge clk); #5;
    endtask
    task automatic begin_load(input integer size, input logic [1:0] src);
        rst_n=0; rom=0; app=0; read_req=0; tick();
        rst_n=1; words=size; source=src; start=1; tick(); start=0; #1;
    endtask
    task automatic push(input integer value, input logic final_word);
        if (!ready) $fatal(1,"not ready");
        data=value; last=final_word; valid=1; tick(); valid=0;
    endtask
    task automatic rejected;
        if (fault!==1 || ready || locked || response || result!==0)
            $fatal(1,"expected load failure");
    endtask
    task automatic check_read(input logic instruction, input integer index,
                              input logic allowed, input integer expected);
        fetch=instruction; offset=index; read_req=1; #1;
        if (error !== !allowed) $fatal(1,"access decision at %x",index);
        tick(); read_req=0;
        if (response !== allowed || result !== expected) $fatal(1,"data at %x",index);
        tick();
        if (response || result!==0) $fatal(1,"stale reply");
    endtask
    initial begin
        tick(); cold_n=1;
        begin_load(0,0); rejected();
        begin_load(Words+1,0); rejected();
        begin_load(1,3); rejected();
        begin_load(2,1); push(7,1); rejected();
        begin_load(1,1); push(7,0); rejected();
        begin_load(2,1); grant=0; tick(); rejected(); grant=1;
        begin_load(2,1); start=1; tick(); start=0; rejected();
        begin_load(2,1); push(7,0); abort_req=1; tick(); abort_req=0; tick();
        if (locked || ready || fault) $fatal(1,"partial load survived abort");

        begin_load(Words,2);
        words=1; source=3; rom=1;
        check_read(0,0,0,0);
        for (integer i=0;i<Words;i++) push(i+11,i==Words-1);
        if (!locked || length!=Words || loaded_source!=2) $fatal(1,"metadata");
        valid=1; data='1; start=1; tick(); start=0; valid=0;
        if (!locked || ready) $fatal(1,"reopened loader");
        // Change address on every beat to check the delayed lane selection.
        read_req=1; fetch=0;
        for (integer j=0;j<Words;j++) begin
            offset=j; tick();
            if (response!==1 || result!==j+11) $fatal(1,"stream mismatch at %0d",j);
        end
        read_req=0; tick();
        check_read(0,0,1,11);
        check_read(0,Words-1,1,Words+10);
        check_read(0,Words,0,0);
        check_read(0,32'h80000000,0,0);
        check_read(1,0,0,0);
        fetch=0; read_req=1; tick(); rom=0; app=1; read_req=0; #1;
        if (response || result!==0) $fatal(1,"verifier response crossed handoff");
        check_read(1,0,1,11);
        check_read(0,0,0,0);
        rom=1; check_read(1,0,0,0); rom=0;
        fetch=1; read_req=1; tick(); app=0; read_req=0; #1;
        if (response || result!==0) $fatal(1,"fetch survived revocation");

        begin_load(1,0); push(99,1); app=1;
        check_read(1,0,1,99);
        check_read(1,1,0,0);
        check_read(1,Words-1,0,0);
        read_req=1; offset=0; tick(); abort_req=1; #1;
        if (locked || response || result!==0) $fatal(1,"abort leak");
        $display("PASS: bounded image load, immutable verifier/fetch window, reset and stale-tail isolation");
        $finish;
    end
    initial #500000 $fatal(1,"timeout");
endmodule
`default_nettype wire
