// tb_drbg.sv - SHAKE-256 DRBG testbench
//
// Drives the DRBG MMIO through a reseed / generate sequence and checks the
// output words against the reference vectors in kat/drbg.txt.

`timescale 1ns/1ps

module tb_drbg;

    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg        rst_n;
    reg        bus_req, bus_we;
    reg [7:0]  bus_addr;
    reg [31:0] bus_wdata;
    wire [31:0] bus_rdata;
    wire        bus_ack, irq_done;

    wire        perm_req;
    wire [1599:0] perm_state_in;
    wire        perm_done;
    wire [1599:0] perm_state_out;

    drbg dut (
        .clk(clk), .rst_n(rst_n),
        .bus_req(bus_req), .bus_we(bus_we),
        .bus_addr(bus_addr), .bus_wdata(bus_wdata),
        .bus_rdata(bus_rdata), .bus_ack(bus_ack), .irq_done(irq_done),
        .perm_req(perm_req), .perm_state_in(perm_state_in),
        .perm_done(perm_done), .perm_state_out(perm_state_out)
    );

    keccak_engine u_keccak (
        .clk(clk), .rst_n(rst_n),
        .c0_req(perm_req), .c0_state_in(perm_state_in),
        .c0_done(perm_done), .c0_state_out(perm_state_out),
        .c1_req(1'b0), .c1_state_in(1600'b0), .c1_done(), .c1_state_out()
    );

    integer failures = 0;
    integer tests    = 0;

    task bus_write;
        input [7:0]  addr;
        input [31:0] data;
        begin
            @(negedge clk);
            bus_req = 1'b1; bus_we = 1'b1;
            bus_addr = addr; bus_wdata = data;
            @(negedge clk);
            bus_req = 1'b0; bus_we = 1'b0;
        end
    endtask

    task bus_read;
        input  [7:0]  addr;
        output [31:0] val;
        begin
            @(negedge clk);
            bus_req = 1'b1; bus_we = 1'b0; bus_addr = addr;
            @(posedge clk);       // DUT latches registered reads here
            @(negedge clk);       // bus_rdata reflects the latched value
            val = bus_rdata;
            bus_req = 1'b0;
        end
    endtask

    task wait_done;
        reg [31:0] st;
        integer t;
        begin : wait_done_body
            t = 0;
            repeat (200000) begin
                bus_read(8'h24, st);
                if (st[1] == 1'b1) disable wait_done_body;   // done
                t = t + 1;
            end
            $display("[%0t] FAIL: timeout waiting DRBG done", $time);
            failures = failures + 1;
        end
    endtask

    task reseed_entropy;
        input [31:0] e0, e1, e2, e3, e4, e5, e6, e7;
        begin
            bus_write(8'h34, e0);
            bus_write(8'h34, e1);
            bus_write(8'h34, e2);
            bus_write(8'h34, e3);
            bus_write(8'h34, e4);
            bus_write(8'h34, e5);
            bus_write(8'h34, e6);
            bus_write(8'h34, e7);
            bus_write(8'h20, 32'h2);   // reseed

            wait_done;
        end
    endtask

    task check_gen;
        input [15:0] nbytes;
        input [31:0] w0, w1, w2, w3, w4, w5, w6, w7,
                     w8, w9, w10, w11, w12, w13, w14, w15;
        reg [31:0] exp [0:15];
        reg [31:0] rdata;
        integer i, nw, mism;
        begin
            tests = tests + 1;
            mism = 0;
            exp[0]=w0; exp[1]=w1; exp[2]=w2; exp[3]=w3;
            exp[4]=w4; exp[5]=w5; exp[6]=w6; exp[7]=w7;
            exp[8]=w8; exp[9]=w9; exp[10]=w10; exp[11]=w11;
            exp[12]=w12; exp[13]=w13; exp[14]=w14; exp[15]=w15;
            nw = (nbytes + 3) / 4;

            bus_write(8'h20, {16'h0, nbytes[7:0], 7'b0, 1'b1});  // generate + byte_count
            wait_done;

            for (i = 0; i < nw; i = i + 1) begin
                bus_read(8'h28, rdata);
                if (rdata !== exp[i]) begin
                    mism = mism + 1;
                    $display("[%0t] FAIL: word %0d got %08h want %08h", $time, i, rdata, exp[i]);
                end
            end
            if (mism == 0) begin
                $display("[%0t] PASS (generate %0d bytes): output matches", $time, nbytes);
            end else begin
                failures = failures + 1;
            end
        end
    endtask

    // issue a command that must be refused: halted=1, done=0
    task expect_refused;
        input [8*40-1:0] name;
        input [31:0]     cmd;
        reg [31:0] st;
        begin
            tests = tests + 1;
            bus_write(8'h20, cmd);
            repeat (100) @(posedge clk);
            bus_read(8'h24, st);
            if (st[3] !== 1'b1 || st[1] !== 1'b0) begin
                $display("FAIL: %0s not refused (status %08h)", name, st);
                failures = failures + 1;
            end else $display("PASS: %0s refused", name);
        end
    endtask

    reg [31:0] big [0:25];
    integer    k;
    reg        leak;

    task automatic seed_first;
        reseed_entropy(32'h17ba5d00, 32'h8b2ed174, 32'hffa245e8, 32'h7316b95c,
                       32'he78a2dd0, 32'h5bfea144, 32'hcf7215b8, 32'h43e6892c);
    endtask
    reg [31:0] value;

    initial begin
        if ($test$plusargs("trace")) begin
            $dumpfile("build/tb_drbg.vcd");
            $dumpvars(0, tb_drbg);
        end

        rst_n = 1'b0;
        bus_req = 1'b0; bus_we = 1'b0; bus_addr = 8'h0; bus_wdata = 32'h0;
        #20 rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // unseeded: generate must be refused
        expect_refused("generate before seeding", {16'h0, 8'd32, 8'h01});

        // reseed without 8 fresh entropy words must be refused
        bus_write(8'h34, 32'hdeadbeef);
        expect_refused("reseed with 1 entropy word", 32'h2);
        bus_write(8'h20, 32'h4);          // soft reset: drop the partial entropy
        expect_refused("generate after soft reset", {16'h0, 8'd32, 8'h01});

        // seed with entropy E1
        reseed_entropy(32'h17ba5d00, 32'h8b2ed174, 32'hffa245e8, 32'h7316b95c,
                       32'he78a2dd0, 32'h5bfea144, 32'hcf7215b8, 32'h43e6892c);

        // generate 32 bytes
        check_gen(16'd32,
                  32'h10859035, 32'h8f3e4942, 32'h86a18def, 32'h1896fb2c,
                  32'h86b49138, 32'h9222054d, 32'h2719674d, 32'hd7c64e22,
                  32'h0, 32'h0, 32'h0, 32'h0,
                  32'h0, 32'h0, 32'h0, 32'h0);

        // generate 16 bytes
        check_gen(16'd16,
                  32'h48566dd2, 32'h65476265, 32'hb677f28d, 32'hbed21cb9,
                  32'h0, 32'h0, 32'h0, 32'h0,
                  32'h0, 32'h0, 32'h0, 32'h0,
                  32'h0, 32'h0, 32'h0, 32'h0);

        // reseed with entropy E2
        reseed_entropy(32'hf54ea700, 32'h91ea439c, 32'h2d86df38, 32'hc9227bd4,
                       32'h65be1770, 32'h015ab30c, 32'h9df64fa8, 32'h3992eb44);

        // generate 64 bytes
        check_gen(16'd64,
                  32'h14f75571, 32'he905da39, 32'h3717c071, 32'h5aad9852,
                  32'ha6191e9b, 32'h34751be2, 32'h0173f432, 32'h9ea91a52,
                  32'h717a7119, 32'h280aace4, 32'h44843d2d, 32'hb1c25e9b,
                  32'h086999ae, 32'hec1ad39d, 32'he2ab0ddb, 32'habf39a70);

        // generate 32 bytes
        check_gen(16'd32,
                  32'h0cf22aab, 32'h7cfd3899, 32'h5d38e2cf, 32'h5c810737,
                  32'hfe455b68, 32'h059ddf2a, 32'hd6ecb0d8, 32'h8ae19005,
                  32'h0, 32'h0, 32'h0, 32'h0,
                  32'h0, 32'h0, 32'h0, 32'h0);

        // maximum request: no output window may equal the next state
        bus_write(8'h20, {16'h0, 8'd104, 8'h01});
        wait_done;
        for (k = 0; k < 26; k = k + 1) bus_read(8'h28, big[k]);
        tests = tests + 1;
        leak = 0;
        for (k = 0; k <= 18; k = k + 1)
            if ({big[k+7], big[k+6], big[k+5], big[k+4],
                 big[k+3], big[k+2], big[k+1], big[k]} === dut.drbg_state) leak = 1;
        if (leak || ^big[25] === 1'bx) begin
            $display("FAIL: 104-byte output exposes the next state or is undefined");
            failures = failures + 1;
        end else $display("PASS: next state not present in output");

        // above the maximum, and reseeding twice on the same entropy
        expect_refused("generate 105 bytes", {16'h0, 8'd105, 8'h01});
        expect_refused("reseed without fresh entropy", 32'h2);

        // A partial final word must be zero padded. Continuous reads
        // consume each word once and return zero at the end.
        bus_write(8'h20, 4);
        seed_first;
        bus_write(8'h20, 32'h501);
        wait_done;
        @(negedge clk);
        bus_req = 1; bus_we = 0; bus_addr = 8'h28;
        @(negedge clk);
        if (bus_rdata !== 32'h10859035) $fatal(1,"first output word");
        @(negedge clk);
        if (bus_rdata !== 32'h42) $fatal(1,"partial output word");
        @(negedge clk);
        if (bus_rdata !== 0 || dut.words !== 0) $fatal(1,"exhausted output");
        bus_req = 0;
        tests = tests + 1;

        // Cancel after arbitration. No pending result may seed a later job.
        bus_write(8'h20, 32'h2001);
        repeat (6) @(negedge clk);
        bus_write(8'h20, 4);
        bus_read(8'h24, value);
        if (value !== 4) $fatal(1,"reset must wait for stale result");
        repeat (40) @(negedge clk);
        bus_read(8'h24, value);
        if (value !== 5 || dut.drbg_state !== 0 || dut.entropy !== 0 ||
            dut.words !== 0 || perm_state_in !== 0) $fatal(1,"reset cleanup");
        tests = tests + 1;
        seed_first;
        expect_refused("empty generation", 32'h1);
        seed_first;
        expect_refused("overlapping commands", 32'h3);
        for (k = 0; k < 9; k = k + 1) bus_write(8'h34, k);
        expect_refused("overfilled seed", 32'h2);

        seed_first;
        for (k = 0; k < 1000; k = k + 1) begin
            bus_write(8'h20, 32'h101);
            wait_done;
            bus_read(8'h28, value);
            if (value[31:8] !== 0) $fatal(1,"one-byte padding");
        end
        bus_read(8'h2c, value);
        if (value !== 1000) $fatal(1,"generation counter");
        bus_read(8'h24, value);
        if (value !== 7) $fatal(1,"reseed boundary");
        expect_refused("generation after limit", 32'h101);
        seed_first;
        bus_read(8'h2c, value);
        if (value !== 0) $fatal(1,"counter after reseed");
        bus_read(8'h28, value);
        if (value !== 0 || dut.entropy !== 0) $fatal(1,"stale data after reseed");
        tests = tests + 1;

        #10;
        if (failures == 0)
            $display("PASS: %0d/%0d DRBG tests passed", tests, tests);
        else
            $display("FAIL: %0d DRBG checks failed", failures);
        $finish;
    end

endmodule
