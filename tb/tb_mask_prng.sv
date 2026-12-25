// tb_mask_prng.sv - mask generator against the eSTREAM Trivium vector and a
// one-bit-per-step model
`default_nettype none
`timescale 1ns/1ps

module tb_mask_prng;
    reg clk = 0, rst_n = 0, seed_we = 0, ready = 0;
    always #5 clk = ~clk;
    reg  [31:0]  seed = 0;
    wire         warming, valid;
    wire [63:0]  rnd;
    mask_prng dut (.clk(clk), .rst_n(rst_n), .seed_we(seed_we), .seed(seed),
                   .warming(warming), .valid(valid), .ready(ready), .rnd(rnd));

    reg  [288:1] m;
    reg  [159:0] sd;
    reg  [63:0]  want;
    integer      errors = 0, i, t, k;

    task model_step(output reg z);
        reg a, b, c;
        begin
            a = m[66] ^ m[93]; b = m[162] ^ m[177]; c = m[243] ^ m[288];
            z = a ^ b ^ c;
            a = a ^ (m[91] & m[92]) ^ m[171];
            b = b ^ (m[175] & m[176]) ^ m[264];
            c = c ^ (m[286] & m[287]) ^ m[69];
            m[288:178] = {m[287:178], b};
            m[177:94]  = {m[176:94], a};
            m[93:1]    = {m[92:1], c};
        end
    endtask

    reg z;
    initial begin
        repeat (3) @(negedge clk);
        rst_n = 1;
        repeat (30) begin
            @(negedge clk);
            if (valid) errors = errors + 1;          // never valid unseeded
        end
        for (t = 0; t < 6; t = t + 1) begin
            // Test 0: eSTREAM set 1 vector 0 (key 80 00 .. 00, IV 0)
            sd = (t == 0) ? 160'h100 << 64 : {$random, $random, $random, $random, $random};
            for (i = 0; i < 5; i = i + 1) begin
                seed_we = 1; seed = sd[i*32 +: 32];
                @(negedge clk);
                if (valid) errors = errors + 1;
            end
            seed_we = 0;
            m = 0;
            m[80:1]    = sd[79:0];
            m[173:94]  = sd[159:80];
            m[288:286] = 3'b111;
            for (i = 0; i < 1152; i = i + 1) model_step(z);
            k = 0;
            while (!valid) begin @(negedge clk); k = k + 1; end
            if (k != 18) errors = errors + 1;
            for (k = 0; k < 50; k = k + 1) begin
                for (i = 0; i < 64; i = i + 1) begin model_step(z); want[i] = z; end
                if (rnd !== want) errors = errors + 1;
                if (t == 0 && k == 0 && rnd !== 64'h9C7A0D73FF86EB38) errors = errors + 1;
                if (t == 0 && k == 1 && rnd !== 64'h0D5420443AF18DAF) errors = errors + 1;
                ready = 0;
                @(negedge clk);
                if (rnd !== want) errors = errors + 1;   // holds until consumed
                ready = 1;
                @(negedge clk);
                ready = 0;
            end
        end
        if (errors == 0) $display("PASS: mask generator matches Trivium");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
`default_nettype wire
