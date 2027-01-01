// Ending an XOF exactly at a rate boundary must leave the sponge available
// for a new message. A further read must request the next block just once.
`timescale 1ns/1ps
`default_nettype none
module tb_kem_sponge;
    logic clk=0, rst_n=0, start=0, wipe=0, push=0, last=0, pop=0;
    logic [5:0] rate=42;
    logic [63:0] din=0, rnd=0;
    wire ready, valid, clean;
    wire [63:0] dout;
    wire [31:0] word_out = dout[31:0] ^ dout[63:32];
    kem_sponge dut (.*);
    always #5 clk = !clk;
    always @(posedge clk) rnd <= {$random, $random};
    initial #250000 $fatal(1,"TIMEOUT: private sponge");

    task absorb(input [5:0] words, input [31:0] padded);
        begin
            rate=words;
            start=1;
            @(negedge clk);
            start=0;
            while (!ready) @(negedge clk);
            din={32'hdeadbeef,padded ^ 32'hdeadbeef};
            push=1;
            last=1;
            @(negedge clk);
            push=0;
            last=0;
        end
    endtask
    task take_word(input logic check, input [31:0] expected);
        begin
            pop=1;
            while (!valid) @(negedge clk);
            if (check && word_out !== expected)
                $fatal(1,"FAIL: got %h expected %h",word_out,expected);
            @(negedge clk);
            pop=0;
        end
    endtask
    localparam logic [255:0] Abc = 256'h3215431145e2bf465b529d3e6e085f85bd90d36b2d175c04b225e24fa75d983a;
    localparam logic [255:0] Long = 256'h41edbadec68bd6b4d86e60e1a327553792b685b8dbfe23ea31de9c55ad404005;
    initial begin
        repeat (3) @(negedge clk);
        rst_n=1;
        while (!clean) @(negedge clk);
        for (int extra=0; extra<2; extra++) begin
            absorb(42,32'h1f); // SHAKE128 of the empty string
            repeat (41) take_word(0,0);
            take_word(1,32'ha9fcb07c);
            repeat (10) @(negedge clk);
            if (extra != 0) take_word(1,32'hfde17b76);
            absorb(34,32'h06636261); // SHA3-256("abc")
            for (int i=0;i<8;i++) take_word(1,Abc[i*32+:32]);
        end
        // SHA3-256 of 140 letters "a": a full block, then one word and padding.
        rate=34;
        start=1;
        @(negedge clk);
        start=0;
        for (int i=0;i<36;i++) begin
            while (!ready) @(negedge clk);
            din={32'h5a5a1234,(i==35 ? 32'h06 : 32'h61616161) ^ 32'h5a5a1234};
            push=1;
            last=i==35;
            @(negedge clk);
            push=0;
            last=0;
        end
        for (int i=0;i<8;i++) take_word(1,Long[i*32+:32]);
        wipe=1;
        @(negedge clk);
        wipe=0;
        while (!clean) @(negedge clk);
        if (dout !== 0) $fatal(1,"FAIL: sponge not cleared");
        $display("PASS: private SHAKE boundary, continuation and restart");
        $finish;
    end
endmodule
`default_nettype wire
