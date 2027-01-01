// SPDX-License-Identifier: Apache-2.0
// Verifier cases that valid signatures almost never reach: rounding at every
// Decompose boundary, with and without a hint, and erasure of each address.
`timescale 1ns/1ps
`default_nettype none
module tb_mldsa_edges;
    localparam integer Q = 8380417, Alpha = 523776;
    logic clk=0, rst_n=0, start=0, abort_i=0, valid=0, last=0;
    logic [31:0] message_bytes=0;
    logic [7:0] context_bytes=0, octet=0;
    wire ready, idle, done, verified;
    wire [255:0] signer_o;
    logic [22:0] coefficient=0;
    integer checks=0, clocks;
    quarc_mldsa_verify #(.ScrubWorkspace(1)) dut (.*);
    always #5 clk = !clk;
    task automatic tick;
        @(negedge clk);
    endtask

    // FIPS 204 Algorithms 36 and 40, written from the standard.
    function automatic [3:0] use_hint(input integer r, input logic h);
        integer r0, r1;
        r0 = r % Alpha;
        if (r0 > Alpha/2) r0 = r0-Alpha;
        if (r-r0 == Q-1) begin r1 = 0; r0 = r0-1; end
        else r1 = (r-r0)/Alpha;
        if (h) r1 = r0 > 0 ? (r1+1)%16 : (r1+15)%16;
        use_hint = r1[3:0];
    endfunction

    task automatic check(input integer r, input logic h);
        coefficient = r[22:0];
        dut.impl.row = 0;
        dut.impl.idx = 0;
        dut.impl.hint = 0;
        dut.impl.hints[0] = 0;
        dut.impl.hints[55] = {7'b0,h};
        dut.impl.state = dut.impl.LoadW;
        clocks = 0;
        do begin
            tick();
            clocks++;
            if (clocks > 20) $fatal(1,"FAIL: rounding timeout %d",r);
        end while (dut.impl.state == dut.impl.RoundW);
        if (dut.impl.low_nibble !== use_hint(r,h))
            $fatal(1,"FAIL: coefficient %d hint %b got %d expected %d",r,h,dut.impl.low_nibble,use_hint(r,h));
        checks++;
    endtask

    task automatic fill;
        for (int i=0;i<5200;i++) dut.impl.packed_input[i] = '1;
        for (int i=0;i<2048;i++) dut.impl.poly.mem[i] = '1;
        for (int i=0;i<768;i++) dut.impl.w1[i] = '1;
        for (int i=0;i<64;i++) dut.impl.digest[i] = '1;
        for (int i=0;i<61;i++) dut.impl.hints[i] = '1;
        for (int i=0;i<48;i++) dut.impl.challenge[i] = '1;
        for (int i=0;i<32;i++) dut.impl.rho[i] = '1;
    endtask

    task automatic check_erased;
        clocks = 0;
        while (!idle) begin
            tick();
            clocks++;
            if (clocks > 5300) $fatal(1,"FAIL: erase timeout");
        end
        for (int i=0;i<5200;i++) if (dut.impl.packed_input[i] !== 0) $fatal(1,"FAIL: input residue %d",i);
        for (int i=0;i<2048;i++) if (dut.impl.poly.mem[i] !== 0) $fatal(1,"FAIL: polynomial residue %d",i);
        for (int i=0;i<768;i++) if (dut.impl.w1[i] !== 0) $fatal(1,"FAIL: w1 residue %d",i);
        for (int i=0;i<64;i++) if (dut.impl.digest[i] !== 0) $fatal(1,"FAIL: digest residue %d",i);
        for (int i=0;i<61;i++) if (dut.impl.hints[i] !== 0) $fatal(1,"FAIL: hint residue %d",i);
        for (int i=0;i<48;i++) if (dut.impl.challenge[i] !== 0) $fatal(1,"FAIL: challenge residue %d",i);
        for (int i=0;i<32;i++) if (dut.impl.rho[i] !== 0) $fatal(1,"FAIL: rho residue %d",i);
        if ({dut.impl.buffer,dut.impl.signs,dut.impl.residue,dut.impl.high,dut.impl.packed_q,
             dut.impl.w_q,dut.impl.pick,dut.impl.hint,dut.impl.mismatch} !== 0)
            $fatal(1,"FAIL: register residue");
    endtask

    initial begin
        repeat (2) tick();
        rst_n=1;
        while (!idle) tick();
        force dut.impl.poly_result = coefficient;
        for (int k=0;k<=16;k++)
            for (int d=-3;d<=3;d++)
                for (int h=0;h<2;h++) begin
                    if (k*Alpha+d >= 0 && k*Alpha+d < Q) check(k*Alpha+d,h[0]);
                    if (k*Alpha+Alpha/2+d < Q) check(k*Alpha+Alpha/2+d,h[0]);
                end
        release dut.impl.poly_result;
        // Sums and products must be canonical, so Q itself becomes zero.
        for (int n=-2;n<=2;n++) begin
            if (dut.impl.poly.addq(23'(Q-5),23'(n+5)) !== 23'(n<0 ? Q+n : n))
                $fatal(1,"FAIL: sum boundary %0d",n);
            force dut.impl.poly.product = 46'(Q)+46'(n);
            #1;
            if (dut.impl.poly.canonical !== 24'(n<0 ? Q+n : n))
                $fatal(1,"FAIL: reduction boundary %0d",n);
            release dut.impl.poly.product;
        end
        // Matrix sampling must reject Q itself and accept Q-1.
        for (int n=0;n<4;n++) begin
            force dut.impl.output_valid = 1'b1;
            force dut.impl.squeezed = n[1] ? 8'hff : 8'h7f;
            dut.impl.buffer = n[0] ? 28'h0e00100 : 28'h0e00000;
            dut.impl.bits = 2;
            dut.impl.state = dut.impl.Sample;
            tick();
            if (dut.impl.state !== (n[0] ? dut.impl.Sample : dut.impl.AddProduct))
                $fatal(1,"FAIL: matrix sample boundary %0d",n);
            release dut.impl.output_valid;
            release dut.impl.squeezed;
            rst_n=0; tick(); rst_n=1;
            while (!idle) tick();
        end
        // Both verdicts must erase everything, starting from address zero.
        fill(); dut.impl.pos = 99; dut.impl.state = dut.impl.Accept; tick(); check_erased();
        fill(); dut.impl.pos = 99; dut.impl.state = dut.impl.Reject; tick(); check_erased();
        fill(); dut.impl.pos = 99; dut.impl.state = dut.impl.Compare;
        abort_i=1; tick(); abort_i=0; check_erased();
        fill(); dut.impl.pos = 99; dut.impl.state = dut.impl.Compare;
        rst_n=0; tick(); rst_n=1; check_erased();
        if (checks < 400) $fatal(1,"FAIL: only %d rounding checks",checks);
        $display("PASS ML-DSA-65 %0d rounding boundaries and complete erasure",checks);
        $finish;
    end
endmodule
`default_nettype wire
