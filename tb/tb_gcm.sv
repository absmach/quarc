// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_gcm;
    wire gcm_clean;
    logic clk=0, rst_n=0, grant=1, abort_op=0, start=0, decrypt;
    logic [255:0] key, k;
    logic [95:0] iv, nonce;
    logic [15:0] aad_bytes, data_bytes;
    logic [127:0] expected_tag, tag, cipher[0:255];
    logic in_valid=0, in_aad, in_last, out_ready=0;
    logic [127:0] in_data;
    wire ready, done, error, in_ready, out_valid, out_tag, out_last;
    wire [4:0] out_bytes;
    wire [127:0] out_data;
    integer fd, cases, alen, size, id;
    logic por_n=0;
    logic [31:0] tx_domain=0;
    wire issued, exhausted;
    wire [95:0] tx_iv;
    logic [63:0] spent=0;
    quarc_gcm_packets dut (.rx_iv(iv), .*);
    always @(posedge clk) begin
        if (issued) begin
            if (decrypt || !ready || !start || tx_iv !== {tx_domain,spent} || exhausted)
                $fatal(1,"nonce allocation %d",spent);
            spent <= spent + 1'b1;
        end else if (tx_iv !== 0 || (start && ready && !decrypt))
            $fatal(1,"missing or stale IV");
    end
    always #5 clk=!clk;
    initial #2000000 $fatal(1,"timeout %d",id);
    always @(posedge clk) begin
        if (!out_valid && {out_tag,out_last,out_bytes,out_data} !== 0) $fatal(1,"output leak");
        if (out_valid && (in_ready || ready || !grant || abort_op || !rst_n))
            $fatal(1,"output isolation");
        if (ready && (dut.engine.secret !== 0 || dut.engine.h !== 0 || dut.engine.q !== 0 || dut.engine.mask !== 0 ||
                      dut.engine.aes.rk !== 0 || dut.engine.aes.prev !== 0)) $fatal(1,"key residue");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic clean;
        while (!ready) tick();
        for (integer n=0;n<256;n++)
            if (dut.engine.quarantine[n] !== 0) $fatal(1,"RAM residue %d",n);
    endtask
    function automatic [127:0] pattern(input integer offset, count, base);
        pattern=0;
        for (integer i=0;i<16;i++)
            if (offset+i<count) pattern[127-i*8 -: 8]=8'(base+offset+i);
    endfunction
    task automatic launch(input logic dec);
        clean();
        decrypt=dec; start=1; tick(); start=0;
        // Inputs belong to the start handshake only.
        key='1; iv='1; expected_tag='1; aad_bytes=0; data_bytes=0;
    endtask
    task automatic setup_job(input logic dec);
        key=k; iv=dec ? nonce : '1; expected_tag=tag; aad_bytes=alen[15:0]; data_bytes=size[15:0];
        launch(dec);
    endtask
    task automatic send_section(input logic header, input integer count, input logic corrupt);
        for (integer n=0;n<count;n+=16) begin
            while (!in_ready && !error) tick();
            if (error || out_valid) $fatal(1,"input %d",id);
            tick();
            in_aad=header; in_last=count-n<=16;
            in_data=header ? pattern(n,count,0) : decrypt ? cipher[n/16] : pattern(n,count,128);
            if (corrupt && n==0) in_data[127]=!in_data[127];
            // Nonzero padding must never affect authentication or output.
            for (integer j=0;j<16;j++) if (n+j>=count) in_data[127-8*j -: 8]='1;
            in_valid=1; tick(); in_valid=0;
        end
    endtask
    task automatic receive(input logic is_tag, last, input integer count, input logic [127:0] value);
        while (!out_valid && !done && !error) tick();
        repeat (2) begin
            if ({out_valid,out_tag,out_last,out_bytes,out_data} !== {1'b1,is_tag,last,count[4:0],value})
                $fatal(1,"case %d decrypt %b expected %h got %h",id,decrypt,value,out_data);
            tick();
        end
        out_ready=1; tick(); out_ready=0;
    endtask
    task automatic run_packet(input logic dec);
        setup_job(dec);
        send_section(1,alen,0);
        send_section(0,size,0);
        if (dec && size==0) while (!done && !error && !out_valid) tick();
        for (integer n=0;n<size;n+=16)
            receive(0,dec && size-n<=16,size-n<16 ? size-n : 16,
                    dec ? pattern(n,size,128) : cipher[n/16]);
        if (!dec) receive(1,1,16,tag);
        if (!done || error || out_valid) $fatal(1,"completion %d",id);
    endtask
    task automatic expect_error;
        while (!error) begin
            if (done || out_valid || ready) $fatal(1,"failed open %d",id);
            tick();
        end
        if (done || out_valid) $fatal(1,"error output");
        tick();
    endtask
    initial begin
        fd=$fopen("tb/vectors/gcm.mem","r");
        if (!fd || $fscanf(fd,"%d",cases)!=1 || cases!=21) $fatal(1,"vectors");
        repeat (3) tick();
        por_n=1; rst_n=1;
        for (id=0;id<cases;id++) begin
            if ($fscanf(fd,"%d %d %h %h %h",alen,size,k,nonce,tag)!=5) $fatal(1,"header");
            for (integer j=0;j<(size+15)/16;j++)
                if ($fscanf(fd,"%h",cipher[j])!=1) $fatal(1,"ciphertext");
            run_packet(0);
            run_packet(1);
            if (id==0 || id==3) begin
                tag[0]=!tag[0]; setup_job(1); tag[0]=!tag[0];
                send_section(1,alen,0); send_section(0,size,0); expect_error();
            end
            if (id==3) begin
                for (integer n=0;n<2;n++) begin
                    setup_job(1);
                    send_section(1,alen,n==0); send_section(0,size,n==1); expect_error();
                end
                setup_job(1);
                while (!in_ready) tick();
                in_aad=1; in_last=1; in_valid=1; tick(); in_valid=0; expect_error();
                setup_job(1);
                while (!in_ready) tick();
                in_aad=0; in_last=0; in_valid=1; tick(); in_valid=0; expect_error();
                for (integer n=0;n<3;n++) begin
                    setup_job(1);
                    send_section(1,alen,0); send_section(0,size,0);
                    if (n==0) begin
                        abort_op=1; tick(); abort_op=0; expect_error();
                    end else begin
                        while (!out_valid) tick();
                        if (n==1) grant=0; else rst_n=0;
                        #1;
                        if (out_valid || out_data!==0) $fatal(1,"revoked output");
                        tick(); grant=1; rst_n=1;
                        if (n==1) expect_error();
                    end
                end
            end
        end
        data_bytes=4097; launch(1); expect_error(); clean();
        if (spent!=21) $fatal(1,"receive consumed a nonce");
        tx_domain=32'hdeadbeef;
        for (integer n=0;n<5;n++) begin
            data_bytes=n==3 ? 4097 : 0;
            aad_bytes=0; key=k; iv='1;
            launch(0);
            case (n)
                0: begin abort_op=1; tick(); abort_op=0; expect_error(); end
                1: begin rst_n=0; tick(); rst_n=1; end
                2: begin grant=0; tick(); grant=1; expect_error(); end
                3: expect_error();
                4: begin
                    while (!out_valid) tick();
                    if (!out_tag) $fatal(1,"expected tag");
                    abort_op=1; tick(); abort_op=0; expect_error();
                end
            endcase
        end
        clean();
        if (spent!=26 || dut.serial!=26) $fatal(1,"nonce reuse");
        $fclose(fd);
        $display("PASS AES-256-GCM 21 packet pairs, authentication, stalls, framing and cleanup");
        $finish;
    end
endmodule
`default_nettype wire
