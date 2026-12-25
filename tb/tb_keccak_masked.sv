// tb_keccak_masked.sv - masked Keccak against the unmasked keccak_f1600
`default_nettype none
`timescale 1ns/1ps

module tb_keccak_masked;
    reg clk = 0, rst_n = 0;
    always #5 clk = ~clk;

    reg          start = 0, s_we = 0, s_xor = 0, rnd_valid = 0, stall = 0;
    reg  [5:0]   s_addr = 0;
    reg  [31:0]  w0 = 0, w1 = 0;
    reg  [63:0]  rnd = 0;
    wire [31:0]  r0, r1;
    wire         busy, done, rnd_ready;

    keccak_masked dut (
        .clk(clk), .rst_n(rst_n), .start(start), .busy(busy), .done(done),
        .s_we(s_we), .s_xor(s_xor), .s_addr(s_addr), .s_wdata0(w0), .s_wdata1(w1),
        .s_rdata0(r0), .s_rdata1(r1),
        .rnd_valid(rnd_valid), .rnd_ready(rnd_ready), .rnd(rnd));

    reg           ref_start = 0;
    reg  [1599:0] ref_in = 0, model = 0, got;
    wire [1599:0] ref_out;
    wire          ref_done;
    keccak_f1600 u_ref (.clk(clk), .rst_n(rst_n), .start(ref_start),
        .state_in(ref_in), .state_out(ref_out), .done(ref_done));

    always @(negedge clk) begin
        rnd       <= {$random, $random};
        rnd_valid <= !stall || ($random & 1);
    end

    integer i, t, cycles, errors = 0, unmasked = 0;
    reg [31:0] d;

    initial begin
        repeat (4) @(negedge clk);
        rst_n = 1;
        // Test 0 is the all-zero state, 1..5 are random, 6..9 XOR into the result
        for (t = 0; t < 10; t = t + 1) begin
            stall = t[0];
            for (i = 0; i < 50; i = i + 1) begin
                @(negedge clk);
                d      = (t == 0) ? 32'h0 : $random;
                s_we   = 1;
                s_xor  = (t > 5);
                s_addr = i[5:0];
                w1     = $random;
                w0     = d ^ w1;
                model[i*32 +: 32] = s_xor ? (model[i*32 +: 32] ^ d) : d;
            end
            @(negedge clk);
            s_we = 0; start = 1; ref_start = 1; ref_in = model;
            @(negedge clk);
            start = 0; ref_start = 0; cycles = 1;
            while (!done && cycles < 10000) begin
                // Host writes while busy must have no effect
                s_we = (cycles == 100);
                if (r0 !== 0 || r1 !== 0) errors = errors + 1;
                @(negedge clk);
                cycles = cycles + 1;
            end
            s_we  = 0;
            model = ref_out;
            for (i = 0; i < 50; i = i + 1) begin
                s_addr = i[5:0];
                #1 got[i*32 +: 32] = r0 ^ r1;
                if (r1 === 0 || r0 === 0) unmasked = unmasked + 1;
                @(negedge clk);
            end
            if (got !== model) begin
                errors = errors + 1;
                $display("FAIL: test %0d lane0 got %h want %h", t, got[63:0], model[63:0]);
            end
            if (t == 0) begin
                $display("permutation: %0d cycles", cycles);
                if (got[63:0] !== 64'hF1258F7940E1DDE7) errors = errors + 1;
                if (cycles != 1825) errors = errors + 1;
            end
        end
        if (unmasked != 0) errors = errors + 1;
        if (errors == 0) $display("PASS: masked Keccak matches keccak_f1600");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
`default_nettype wire
