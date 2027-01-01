// tb_mlkem_masked.sv - masked noise sampler and range check against plain models
`default_nettype none
`timescale 1ns/1ps

module tb_mlkem_masked;
    reg clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    reg [63:0] rnd = 0;
    always @(negedge clk) rnd = {$random, $random};

    reg         cv = 0, rv = 0;
    reg  [3:0]  b0 = 0, b1 = 0;
    reg  [11:0] w0 = 0, w1 = 0, lo = 0, width = 0;
    wire        cr, co, rr, ro, in0, in1;
    wire [11:0] c0, c1;
    cbd_masked u_cbd (.clk(clk), .rst_n(rst_n), .in_valid(cv), .in_ready(cr), .bits0(b0),
        .bits1(b1), .rnd(rnd[31:0]), .out_valid(co), .coef0(c0), .coef1(c1));
    range_masked u_rng (.clk(clk), .rst_n(rst_n), .in_valid(rv), .in_ready(rr), .w0(w0), .w1(w1),
        .lo(lo), .width(width), .rnd(rnd[40:32]), .out_valid(ro), .in0(in0), .in1(in1));

    integer i, t, d, x, y, yy, top, a, b, want, n = 0, errors = 0, step;

    function integer compress(input integer v, input integer dd);
        compress = (((v << dd) + 1664) / 3329) % (1 << dd);
    endfunction

    // Intermediate sums are reduced too, not only the result.
    always @(posedge clk)
        if (rst_n && (u_cbd.coef0 >= 3329 || u_cbd.coef1 >= 3329)) errors = errors + 1;

    task check_cbd(input [3:0] bits);
        begin
            @(negedge clk);
            b1 = $random; b0 = bits ^ b1; cv = 1;
            @(negedge clk);
            cv = 0; t = 0;
            while (!co && t < 20) begin
                if (cr) errors = errors + 1;            // busy until the result
                @(negedge clk); t = t + 1;
            end
            want = (bits[0] + bits[1] - bits[2] - bits[3] + 3329) % 3329;
            if (!co || c0 >= 3329 || c1 >= 3329 || (c0 + c1) % 3329 != want) begin
                errors = errors + 1;
                if (errors < 5) $display("FAIL: cbd(%b) = %0d + %0d", bits, c0, c1);
            end
            n = n + 1;
        end
    endtask

    task check_range(input integer v, input integer cv_, input integer dd);
        begin
            a = (3329 * cv_ + (3329 << dd) + (1 << dd) - 1 - 1664) >> dd;
            b = (3329 * (cv_ + 1) + (3329 << dd) + (1 << dd) - 1 - 1664) >> dd;
            @(negedge clk);
            case (n % 5)
                0:       w1 = 0;
                1:       w1 = 3328;
                default: w1 = $unsigned($random) % 3329;
            endcase
            w0 = (v + 3329 - w1) % 3329;
            lo = a % 3329; width = b - a; rv = 1;
            @(negedge clk);
            rv = 0; t = 0;
            while (!ro && t < 60) begin
                if (rr) errors = errors + 1;
                @(negedge clk); t = t + 1;
            end
            if (!ro || (in0 ^ in1) !== (compress(v, dd) == cv_)) begin
                errors = errors + 1;
                if (errors < 5) $display("FAIL: range w=%0d y=%0d d=%0d", v, cv_, dd);
            end
            n = n + 1;
        end
    endtask

    initial begin
`ifdef VERILATOR
        step = 1;
`else
        step = 13;      // Icarus is slow
`endif
        repeat (3) @(negedge clk);
        if (co || ro) errors = errors + 1;
        rst_n = 1;
        // Many masks per input: a sum of exactly q is rare
        for (i = 0; i < 16000; i = i + 1) check_cbd(i[3:0]);
        // d = 1: message decoding. d = 4, 10: own value and both neighbours
        for (x = 0; x < 3329; x = x + step) begin
            check_range(x, 0, 1);
            check_range(x, 1, 1);
            for (d = 4; d <= 10; d = d + 6) begin
                top = 1 << d;
                for (y = 0; y < 3; y = y + 1) check_range(x, (compress(x, d) + y + top - 1) % top, d);
            end
        end
        if (errors == 0) $display("PASS: masked sampler and range check, %0d values", n);
        else $display("FAIL: %0d errors in %0d values", errors, n);
        $finish;
    end
endmodule
