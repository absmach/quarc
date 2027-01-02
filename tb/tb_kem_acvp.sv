// SPDX-License-Identifier: Apache-2.0
// Official sample data only. This bench replaces the private slot client
// and supplies d, z or m at the output of the entropy conditioner.
`default_nettype none
`timescale 1ns/1ps
module tb_kem_acvp;
    localparam integer Words=994;
    integer cases;
    string file;
    localparam integer Seed=2, Ek=18, Ct=314, K=586, Coeff=594, Z=978, Hash=986;
    logic [31:0] vectors[];
    logic clk=0, rst_n=0, start=0, wipe=0, keygen=0, encaps=0;
    logic pk_we=0, ct_we=0;
    logic [8:0] addr=0;
    logic [31:0] data=0, entropy=1;
    wire done, clean, failed, pair_valid, key_ready, entropy_ready;
    wire [31:0] pair0, pair1, pk_data, ct_data;
    wire [255:0] session0, session1;
    integer base=0, tc, index, cycles=0;
    logic [31:0] key0, key1;
    always #5 clk=!clk;
    always @(posedge clk) begin
        if (!rst_n) cycles <= 0;
        else if (cycles > 1500000) $fatal(1,"TIMEOUT tcId %0d",tc);
        else cycles <= cycles + 1;
        if (entropy_ready) entropy <= entropy + 1;
    end

    kem_engine dut (
        .clk(clk), .rst_n(rst_n), .start(start), .keygen(keygen), .encaps(encaps),
        .wipe_req(wipe), .done(done), .clean(clean), .abort_op(failed),
        .entropy_valid(1'b1), .entropy_fail(1'b0), .entropy_word(entropy),
        .entropy_ready(entropy_ready), .pair_ready(1'b1), .key_valid(1'b1),
        .pair_valid(pair_valid), .key_ready(key_ready), .key0(key0), .key1(key1),
        .pair0(pair0), .pair1(pair1), .ct_we(ct_we), .pk_we(pk_we),
        .pk_write_addr(addr), .ct_read_addr(addr), .ct_result(ct_data),
        .ct_addr(addr), .pk_addr(addr), .ct_data(data), .pk_data(pk_data),
        .session0(session0), .session1(session1)
    );

    task automatic tick;
        @(negedge clk);
    endtask
    function automatic logic [15:0] join_coeff(input logic [15:0] a,b);
        return (a+b) % 3329;
    endfunction
    task automatic slot_word;
        if (index >= 544) $fatal(1,"extra slot word tcId %0d",tc);
        key1=0;
        if (index < 384) begin
            key0=vectors[base+Coeff+index];
            if (keygen && {join_coeff(pair0[31:16],pair1[31:16]),
                           join_coeff(pair0[15:0],pair1[15:0])} !== key0)
                $fatal(1,"coefficient pair %0d tcId %0d",index,tc);
        end else if (index < 392) begin
            key0=vectors[base+Z+index-384];
            if (keygen && (pair0 ^ pair1) !== key0) $fatal(1,"z tcId %0d",tc);
        end else begin
            integer offset;
            offset=index < 396 ? Hash+2*(index-392) : Ek+2*(index-396);
            key0=vectors[base+offset];
            key1=vectors[base+offset+1];
            if (keygen && {pair1,pair0} !== {key1,key0}) $fatal(1,"slot metadata tcId %0d",tc);
        end
        index=index+1;
    endtask

    initial begin
        if (!$value$plusargs("vectors=%s",file)) file="build/acvp/kem.mem";
        if (!$value$plusargs("cases=%d",cases)) cases=70;
        vectors=new[cases*Words];
        $readmemh(file,vectors);
        for (int n=0;n<cases;n++) begin
            logic [31:0] op;
            logic injecting;
            base=n*Words;
            tc=vectors[base];
            op=vectors[base+1];
            keygen=op[3:0]==2;
            encaps=op[3:0]==5;
            injecting=0;
            index=0;
            rst_n=0; tick(); tick(); rst_n=1;
            while (!clean) tick();
            tick();
            if (!keygen) begin
                pk_we=encaps; ct_we=!encaps;
                for (int j=0;j<(encaps ? 296 : 272);j++) begin
                    addr=j;
                    data=vectors[base+(encaps ? Ek : Ct)+j];
                    tick();
                end
                pk_we=0; ct_we=0;
            end
            start=1; tick(); start=0;
            while (!done && !failed) begin
                if (dut.state == dut.Digest && dut.hash == dut.Condition) begin
                    force dut.h_out={32'b0,vectors[base+Seed+dut.num]};
                    injecting=1;
                end else if (injecting) begin
                    release dut.h_out;
                    injecting=0;
                end
                if (pair_valid || key_ready) slot_word();
                tick();
            end
            if (failed !== op[8] || done !== !op[8]) $fatal(1,"verdict tcId %0d",tc);
            if (!encaps && index != 544) $fatal(1,"incomplete slot tcId %0d",tc);
            wipe=1;
            while (!clean) tick();
            wipe=0;
            if (!op[9]) begin
                if (keygen || encaps)
                    for (int j=0;j<(keygen ? 296 : 272);j++) begin
                        addr=j; #1;
                        if ((keygen ? pk_data : ct_data) !== vectors[base+(keygen ? Ek : Ct)+j])
                            $fatal(1,"public word %0d tcId %0d",j,tc);
                    end
                if (!keygen)
                    for (int j=0;j<8;j++)
                        if ((session0[32*j+:32]^session1[32*j+:32]) !== vectors[base+K+j])
                            $fatal(1,"session tcId %0d",tc);
            end
            $display("%0d/%0d tcId %0d",n+1,cases,tc);
        end
        $display("PASS: %0d ML-KEM-768 engine cases from %s",cases,file);
        $finish;
    end
endmodule
`default_nettype wire
