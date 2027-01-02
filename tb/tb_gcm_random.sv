// AES-256-GCM against software vectors with independent random keys, nonces,
// header and data. tb_gcm covers framing, rejection and cleanup.
`timescale 1ns/1ps
`default_nettype none
module tb_gcm_random;
    wire gcm_clean;
    logic clk=0, rst_n=0, start=0, decrypt=0, in_valid=0, in_aad=0, in_last=0, out_ready=0;
    logic [255:0] key=0;
    logic [95:0] iv=0;
    logic [15:0] aad_bytes=0, data_bytes=0;
    logic [127:0] expected_tag=0, in_data=0;
    wire ready, done, error, in_ready, out_valid, out_tag, out_last;
    wire [4:0] out_bytes;
    wire [127:0] out_data;
    quarc_gcm dut (.grant(1'b1), .abort_op(1'b0), .*);
    always #5 clk=!clk;
    integer fd, cases, alen, size, id, n;
    logic [255:0] k;
    logic [95:0] nonce;
    string vectors;
    logic public_cases;
    logic [127:0] wrong, tag, first, second, aad [0:255], data [0:255], cipher [0:255];
    task tick; @(negedge clk); endtask
    task feed(input logic header, input integer count, input logic dec, input integer flip);
        for (n=0;n<count;n=n+16) begin
            while (!in_ready) tick();
            in_valid=1; in_aad=header; in_last=count-n<=16;
            in_data=header ? aad[n/16] : dec ? cipher[n/16] : data[n/16];
            if (flip/128==n/16) in_data[flip%128]=!in_data[flip%128];
            tick(); in_valid=0;
        end
    endtask
    task run(input logic dec, input integer bad);
        integer left;
        begin
            while (!ready) tick();
            key=k; iv=nonce; decrypt=dec; aad_bytes=alen[15:0]; data_bytes=size[15:0];
            expected_tag=dec ? tag : 0;
            if (bad==0) expected_tag[id%128]=!expected_tag[id%128];
            if (bad==2) expected_tag=wrong;
            start=1; tick(); start=0;
            feed(1,alen,dec,-128); feed(0,size,dec,bad==1 ? 127-(id*37)%((size>16 ? 16 : size)*8) : -128);
            out_ready=1; left=size;
            while (!done && !error) begin
                if (out_valid) begin
                    if (bad>=0) $fatal(1,"case %0d released forged data",id);
                    if (out_tag) begin
                        if (dec || left>0 || out_data !== tag) $fatal(1,"case %0d tag %h",id,out_data);
                    end else begin
                        if (out_data !== (dec ? data[(size-left)/16] : cipher[(size-left)/16]))
                            $fatal(1,"case %0d block %0d is %h",id,(size-left)/16,out_data);
                        left=left-16;
                    end
                end
                tick();
            end
            out_ready=0;
            if (error !== (bad>=0) || (bad<0 && left>0)) $fatal(1,"case %0d verdict",id);
        end
    endtask
    initial begin
        // Files of public vectors add a wrong tag, or zero, to each header.
        public_cases=$value$plusargs("vectors=%s",vectors);
        if (!public_cases) vectors="tb/vectors/gcm_random.mem";
        fd=$fopen(vectors,"r");
        if (!fd || $fscanf(fd,"%d",cases)!=1) $fatal(1,"vectors");
        repeat (3) tick(); rst_n=1;
        for (id=0;id<cases;id=id+1) begin
            if ($fscanf(fd,"%d %d %h %h %h",alen,size,k,nonce,tag)!=5) $fatal(1,"header");
            wrong=0;
            if (public_cases && $fscanf(fd,"%h",wrong)!=1) $fatal(1,"wrong tag");
            for (n=0;n<alen;n=n+16) begin
                if ($fscanf(fd,"%h",first)!=1) $fatal(1,"aad");
                aad[n/16]=first;
            end
            for (n=0;n<size;n=n+16) begin
                if ($fscanf(fd,"%h %h",first,second)!=2) $fatal(1,"data");
                cipher[n/16]=first; data[n/16]=second;
            end
            run(0,-1); run(1,-1); run(1,0);
            if (size>0) run(1,1);
            if (wrong!=0) run(1,2);
        end
        $display("PASS: %0d AES-256-GCM cases from %s",cases,vectors);
        $finish;
    end
    initial #400000000 $fatal(1,"TIMEOUT");
endmodule
`default_nettype wire
