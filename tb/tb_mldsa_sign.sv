// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_mldsa_sign;
    logic clk=0, rst_n=0, wipe_i=0, random_fail=0, random_valid=0;
    logic [31:0] random_word=0;
    wire random_ready, generate_ready, sign_ready, key_valid, fault;
    logic generate_i=0, sign_i=0;
    logic [10:0] public_addr=0;
    wire [7:0] public_byte, signature_byte;
    logic [31:0] message_bytes=0;
    logic [7:0] message_byte=0;
    logic message_valid=0, message_last=0, signature_ready=0;
    wire message_ready, signature_valid, signature_last;
    quarc_mldsa_sign dut (.*);
    logic [22:0] adjusted [0:1535];
    integer cycles=0, fd, out_file, tries=0;
    logic [7:0] expected [0:3308];
    logic allow=0;
    logic [7:0] packet[0:5330];
    logic verify_start=0, verify_valid=0, verify_last=0;
    logic [7:0] verify_input;
    logic [31:0] verify_size;
    wire verify_ready, verify_idle, verify_done, verified;
    quarc_mldsa_verify checker_rtl (
        .clk, .rst_n, .start(verify_start), .abort_i(1'b0),
        .message_bytes(verify_size), .context_bytes(8'b0),
        .valid(verify_valid), .last(verify_last), .octet(verify_input),
        .ready(verify_ready), .idle(verify_idle), .done(verify_done),
        .verified, .signer_o()
    );
    always #5 clk=!clk;
    always @(posedge clk) begin
        cycles <= cycles+1;
        if (cycles>24000000) $fatal(1,"timeout %d",dut.impl.phase);
        if (!signature_valid && (signature_last || signature_byte!==0)) $fatal(1,"output leak");
        if (signature_valid && (!allow || !key_valid || fault)) $fatal(1,"early signature");
        if (dut.impl.phase==dut.impl.Feed) begin
            case (dut.impl.job)
                dut.impl.Mu: if (dut.impl.pos < 64 && dut.impl.prefix !== dut.impl.slot.sk[64+dut.impl.pos])
                    $fatal(1,"tr byte %d",dut.impl.pos);
                dut.impl.Prime: if (dut.impl.pos < 32 && dut.impl.prefix !== dut.impl.slot.sk[32+dut.impl.pos])
                    $fatal(1,"K byte %d",dut.impl.pos);
                dut.impl.Matrix: if (dut.impl.pos < 32 && dut.impl.prefix !== dut.impl.slot.sk[dut.impl.pos])
                    $fatal(1,"rho byte %d",dut.impl.pos);
                default: ;
            endcase
        end
        if (dut.impl.phase==dut.impl.Feed && dut.impl.job==dut.impl.Ball) begin
            if (dut.impl.pos >= 48 || dut.impl.prefix !== dut.impl.signature[dut.impl.pos])
                $fatal(1,"challenge read at %d",dut.impl.pos);
        end
        if (dut.impl.phase==dut.impl.Calculate && dut.impl.part==dut.impl.S1) begin
            if (dut.impl.bits !== (dut.impl.idx[0] ? 5'd4 : 5'd0))
                $fatal(1,"unexpected z packing offset %d",dut.impl.bits);
        end
        // Each low-part check must see the exact S2 result, including
        // the first and last coefficients of every row on every retry.
        if (dut.impl.phase==dut.impl.Calculate) begin
            if (dut.impl.part==dut.impl.S2)
                adjusted[{dut.impl.row,dut.impl.idx}] <= dut.impl.adjusted;
            if (dut.impl.part==dut.impl.T0 &&
                dut.impl.saved !== adjusted[{dut.impl.row,dut.impl.idx}])
                $fatal(1,"S2 replay row %d index %d",dut.impl.row,dut.impl.idx);
        end
        if (dut.impl.phase==dut.impl.Check) begin
            tries <= tries+1;
            $display("attempt %d rejected %b hints %d",dut.impl.nonce,dut.impl.rejected,dut.impl.hints);
        end
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic supply(input logic zero);
        for (integer n=0;n<8;n++) begin
            while (!random_ready) tick();
            tick();
            random_word=zero ? 0 : 32'h03020100+32'h04040404*n;
            random_valid=1; tick(); random_valid=0;
        end
    endtask
    task automatic create;
        while (!generate_ready) tick();
        generate_i=1; tick(); generate_i=0;
        supply(0);
        while (!sign_ready) tick();
    endtask
    task automatic begin_sign(input integer size, input logic zero);
        while (!sign_ready) tick();
        sign_i=1; message_bytes=size; tick(); sign_i=0;
        message_bytes=0;
        supply(zero);
    endtask
    task automatic check_clean;
        if (dut.impl.sk!==0 || dut.impl.rnd!==0 || dut.impl.prime!==0 || dut.impl.local_engine.xof.sponge!==0 ||
            dut.impl.mu!==0 || dut.impl.poly.product!==0 || dut.impl.buffer!==0 || dut.impl.saved!==0) $fatal(1,"residue");
        for (integer n=0;n<4096;n++) if (dut.impl.workspace[n]!==0) $fatal(1,"work %d",n);
        for (integer n=0;n<2048;n++) if (dut.impl.poly.mem[n]!==0) $fatal(1,"poly %d",n);
    endtask
    task automatic verify_output(input integer length, input logic expected_ok);
        if (!verify_idle) $fatal(1,"verifier busy");
        verify_size=length;
        verify_start=1;
        tick();
        verify_start=0;
        for (integer n=0;n<5261+length;n++) begin
            verify_input=packet[n];
            verify_valid=1;
            verify_last=n==5260+length;
            while (!verify_ready) tick();
            tick();
        end
        verify_valid=0;
        verify_last=0;
        while (!verify_done) tick();
        if (verified!==expected_ok) $fatal(1,"RTL verification %d",length);
        tick();
    endtask
    task automatic collect(input logic compare_bytes);
        allow=1;
        for (integer n=0;n<3309;n++) begin
            while (!signature_valid && !fault) tick();
            if (fault || signature_last!==(n==3308)) $fatal(1,"frame %d",n);
            if (n==0) check_clean();
            if (compare_bytes && signature_byte!==expected[n])
                $fatal(1,"signature byte %d got %h expected %h",n,signature_byte,expected[n]);
            packet[1952+n]=signature_byte;
            $fwrite(out_file,"%c",signature_byte);
            if (n%157==0) begin
                automatic logic [7:0] held;
                held=signature_byte;
                repeat(3) tick();
                if (!signature_valid || signature_byte!==held) $fatal(1,"stall");
            end
            signature_ready=1; tick(); signature_ready=0;
        end
        allow=0;
        while (!sign_ready) tick();
        for (integer n=0;n<3309;n++) if (dut.impl.signature[n]!==0) $fatal(1,"sig %d",n);
    endtask
    initial begin
        fd=$fopen("tb/vectors/mldsa-sign.bin","rb");
        if (!fd || $fread(expected,fd)!=3309) $fatal(1,"fixture");
        $fclose(fd);
        out_file=$fopen("build/mldsa-signatures.bin","wb");
        if (!out_file) $fatal(1,"output");
        repeat(3) tick();
        rst_n=1;
        create();
        for (integer n=0;n<1952;n++) begin
            public_addr=n[10:0];
            tick();
            packet[n]=public_byte;
        end
        begin_sign(70,1);
        for (integer n=0;n<70;n++) begin
            while (!message_ready) tick();
            packet[5261+n]=n[7:0];
            message_byte=n[7:0]; message_last=n==69; message_valid=1;
            tick(); message_valid=0;
        end
        collect(1);
        verify_output(70,1);
        packet[5261] ^= 1;
        verify_output(70,0);
        begin_sign(0,0);
        collect(0);
        verify_output(0,1);
        if (tries!=8) $fatal(1,"unexpected rejection count");
        $fclose(out_file);
        begin_sign(2,0);
        while (!message_ready) tick();
        message_last=1; message_valid=1; tick(); message_valid=0;
        if (!fault || key_valid) $fatal(1,"framing");
        create();
        begin_sign(0,0);
        // Interrupt an in-flight internal signature RAM read.
        while (!(dut.impl.phase==dut.impl.Feed && dut.impl.job==dut.impl.Ball &&
                 dut.impl.pos==23)) tick();
        random_fail=1;
        #1;
        if (key_valid || signature_valid || !fault) $fatal(1,"alarm");
        tick(); random_fail=0;
        if (dut.impl.sig_q!==0 || signature_byte!==0) $fatal(1,"challenge residue");
        while (!generate_ready) tick();
        check_clean();
        for (integer n=0;n<4032;n++) if (dut.impl.slot.sk[n]!==0) $fatal(1,"key %d",n);
        // Matrix sampling must reject Q itself and accept Q-1.
        for (integer n=0;n<4;n++) begin
            force dut.impl.valid = 1'b1;
            force dut.impl.octet = n[1] ? 8'hff : 8'h7f;
            dut.impl.buffer = n[0] ? 28'h0e00100 : 28'h0e00000;
            dut.impl.bits = 2;
            dut.impl.phase = dut.impl.Sample;
            tick();
            if (dut.impl.phase !== (n[0] ? dut.impl.Sample : dut.impl.Multiply))
                $fatal(1,"matrix sample boundary %0d",n);
            release dut.impl.valid;
            release dut.impl.octet;
            rst_n=0; tick(); rst_n=1;
            while (!generate_ready) tick();
        end
        $display("PASS ML-DSA signing and verification, %d attempts, framing and wipe",tries);
        $finish;
    end
endmodule
`default_nettype wire
