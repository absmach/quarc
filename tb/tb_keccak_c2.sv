// tb_keccak_c2.sv - Keccak engine 2-client arbitration test
//
// Both clients request in the same cycle with different input states. Each must
// receive the permutation of its own state, and client 0 must be served first.

`timescale 1ns/1ps

module tb_keccak_c2;

    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg           rst_n;
    reg           c0_req, c1_req;
    reg  [1599:0] c0_in, c1_in;
    wire          c0_done, c1_done;
    wire [1599:0] c0_out, c1_out;

    keccak_engine dut (
        .clk(clk), .rst_n(rst_n),
        .c0_req(c0_req), .c0_state_in(c0_in), .c0_done(c0_done), .c0_state_out(c0_out),
        .c1_req(c1_req), .c1_state_in(c1_in), .c1_done(c1_done), .c1_state_out(c1_out)
    );

    reg [1599:0] kat_zero  [0:0];   // permute(0)
    reg [1599:0] kat_count [0:1];   // [0] input lanes i, [1] permute(input)
    integer i;
    integer failures = 0;
    integer c0_at = -1;
    integer c1_at = -1;
    reg [1599:0] c0_got, c1_got;    // state_out is only valid with done

    initial begin
        $readmemh("kat/keccak_f1600_zero.dat", kat_zero);
        $readmemh("kat/keccak_f1600_count.dat", kat_count);
        rst_n = 0; c0_req = 0; c1_req = 0;
        c0_in = 1600'b0; c1_in = kat_count[0];
        #20 rst_n = 1;

        @(negedge clk); c0_req = 1; c1_req = 1;
        @(negedge clk); c0_req = 0; c1_req = 0;

        for (i = 0; i < 1000 && c1_at < 0; i = i + 1) begin
            @(negedge clk);
            if (c0_done && c1_done) begin
                $display("FAIL: both clients done in one cycle"); failures = failures + 1;
            end
            if (c0_done && c0_at < 0) begin c0_at = i; c0_got = c0_out; end
            if (c1_done && c1_at < 0) begin c1_at = i; c1_got = c1_out; end
        end

        if (c0_at < 0 || c1_at < 0) begin
            $display("FAIL: timeout (c0_at=%0d c1_at=%0d)", c0_at, c1_at);
            failures = failures + 1;
        end else if (c0_at >= c1_at) begin
            $display("FAIL: client 0 not served first");
            failures = failures + 1;
        end
        if (c0_got !== kat_zero[0]) begin
            $display("FAIL: c0 output mismatch"); failures = failures + 1;
        end
        if (c1_got !== kat_count[1]) begin
            $display("FAIL: c1 output mismatch"); failures = failures + 1;
        end
        if (failures == 0) $display("PASS: both clients permuted correctly, c0 first");
        $finish;
    end

endmodule
