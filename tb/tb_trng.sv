// tb_trng.sv - health tests and word collection of the TRNG
`default_nettype none
`timescale 1ns/1ps

module tb_trng;
    reg clk = 0, rst_n = 0, noise = 0, req = 0, we = 0;
    always #5 clk = ~clk;
    reg  [7:0]  addr = 0;
    reg  [31:0] wdata = 0;
    wire [31:0] rdata;
    wire        noise_en, irq;
    trng #(.SAMPLE_DIV(1)) dut (.clk(clk), .rst_n(rst_n), .noise_en(noise_en), .noise(noise),
        .bus_req(req), .bus_we(we), .bus_addr(addr), .bus_wdata(wdata), .bus_rdata(rdata), .irq_health(irq));

    // The product divider. Samples must stay that far apart.
    wire slow_en;
    trng #(.SAMPLE_DIV(5)) slow (.clk(clk), .rst_n(rst_n), .noise_en(slow_en), .noise(noise),
        .bus_req(req), .bus_we(we), .bus_addr(addr), .bus_wdata(wdata), .bus_rdata(), .irq_health());
    integer gap = 0, ticks = 0, errors = 0;
    always @(posedge clk) begin
        gap <= (!slow_en || slow.tick) ? 1 : gap + 1;
        if (slow.tick) begin
            ticks <= ticks + 1;
            if (!slow_en || gap != 5) begin errors = errors + 1; $display("FAIL: sample after %0d clocks", gap); end
        end
    end

    // Every sample the TRNG takes, to check the words against
    reg     hist [0:262143];
    integer n = 0;
    always @(posedge clk) if (rst_n && dut.tick) begin hist[n] = dut.sample; n = n + 1; end

    integer i, k, ptr, words, zeros;
    reg [31:0] v;
    reg        ok;

    task bus(input w, input [7:0] a, input [31:0] d);
        begin
            req = 1; we = w; addr = a; wdata = d;
            @(negedge clk);
            req = 0; we = 0; v = rdata;
        end
    endtask
    task check(input cond, input [255:0] name);
        if (!cond) begin errors = errors + 1; $display("FAIL: %0s", name); end
    endtask
    task restart;
        begin
            rst_n = 0; noise = 0;
            repeat (2) @(negedge clk);
            rst_n = 1; n = 0;
            bus(1, 8'h00, 1);
        end
    endtask

    initial begin
        // Only a write to CTRL starts the source
        rst_n = 1;
        bus(1, 8'h04, 1); bus(1, 8'h08, 1); bus(0, 8'h00, 1);
        addr = 0; wdata = 1; repeat (3) @(negedge clk);
        we = 1; repeat (3) @(negedge clk); we = 0;
        check(!noise_en && !slow_en, "started without a CTRL write");

        // Good source: no alarm, nothing before the startup test, fresh bits only
        restart;
        ptr = 1024; words = 0;
        for (i = 0; i < 200000; i = i + 1) begin
            noise = $random;
            if (i % 97 < 2) begin                      // often later than a word takes
                bus(0, (i % 97 == 0) ? 8'h04 : 8'h08, 0);
                if (i % 97 == 0) begin
                    check(!v[1], "alarm on a good source");
                    if (v[0]) check(n >= 1024 + 32, "output before the startup test");
                    ok = v[0];
                end else if (ok) begin
                    ok = 0;                            // word must be new samples in order
                    while (!ok && ptr + 32 <= n) begin
                        ok = 1;
                        for (k = 0; k < 32; k = k + 1) if (hist[ptr+k] !== v[31-k]) ok = 0;
                        ptr = ptr + (ok ? 32 : 1);
                    end
                    check(ok, "word is not made of unused samples");
                    words = words + 1;
                end else check(v == 0, "RANDOM not zero without a word");
            end else @(negedge clk);
        end
        check(words > 1500, "too few words");
        check(ticks > 39000, "slow source missed samples");

        // Run of 60 equal samples passes, 61 fails
        restart;
        for (i = 0; i < 200; i = i + 1) begin noise = i[0]; @(negedge clk); end
        noise = 0; @(negedge clk);
        noise = 1; repeat (60) @(negedge clk);
        noise = 0; repeat (6) @(negedge clk);
        check(!irq, "alarm on a run of 60");
        noise = 1; repeat (61) @(negedge clk);
        noise = 0; repeat (6) @(negedge clk);
        bus(0, 8'h04, 0);
        check(irq && v[1] && v[2] && !v[3] && !v[0], "run of 61 not caught");
        check(!noise_en, "source still on after a failure");
        bus(0, 8'h08, 0);
        check(v == 0, "output after a failure");
        bus(1, 8'h00, 0); bus(1, 8'h00, 1);
        repeat (2000) begin noise = $random; @(negedge clk); end
        bus(0, 8'h04, 0);
        check(v[1] && !v[0], "failure cleared without reset");

        // 90 percent ones in short runs: only the proportion test can see it
        restart;
        for (i = 0; i < 3000; i = i + 1) begin noise = (i % 10 != 0); @(negedge clk); end
        bus(0, 8'h04, 0);
        check(v[3] && !v[2] && v[1], "bias not caught");

        // Disabling drops collected bits and repeats the startup test
        restart;
        repeat (1200) begin noise = $random; @(negedge clk); end
        bus(0, 8'h04, 0); check(v[0] && v[4], "no word after startup");
        bus(1, 8'h00, 0);
        bus(0, 8'h04, 0); check(!v[0] && !v[4], "word kept after disable");

        if (errors == 0) $display("PASS: TRNG, %0d words checked", words);
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
`default_nettype wire
