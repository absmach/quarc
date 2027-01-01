// tb_sha3_masked.sv - masked SHA-3 against the Python sweep vectors
//
// Even cases use the register sequence written for sha3.v, odd cases pass the
// message and the output as two shares.
`default_nettype none
`timescale 1ns/1ps

module tb_sha3_masked;
    reg clk = 0, rst_n = 0, bus_req = 0, bus_we = 0;
    always #5 clk = ~clk;
    reg  [7:0]  bus_addr = 0;
    reg  [31:0] bus_wdata = 0;
    wire [31:0] bus_rdata;
    wire        bus_gnt, irq;
    sha3_masked dut (.clk(clk), .rst_n(rst_n), .bus_req(bus_req), .bus_we(bus_we),
        .bus_addr(bus_addr), .bus_wdata(bus_wdata), .bus_gnt(bus_gnt),
        .bus_rdata(bus_rdata), .irq_done(irq));

    integer waited;
    task xfer(input we, input [7:0] addr, input [31:0] data, output [31:0] val);
        begin
            bus_req = 1; bus_we = we; bus_addr = addr; bus_wdata = data;
            waited = 0;
            #1;
            while (!bus_gnt && waited < 5000) begin
                @(negedge clk); #1;
                waited = waited + 1;
            end
            if (!bus_gnt) begin $display("FAIL: bus hang at %h", addr); $finish; end
            @(negedge clk);
            bus_req = 0;
            val = bus_rdata;
        end
    endtask
    reg [31:0] dummy;
    task wr(input [7:0] addr, input [31:0] data); xfer(1'b1, addr, data, dummy); endtask

    // Every write into the state needs fresh mask bits for the next one.
    reg [63:0] last_rnd;
    reg        wrote = 0;
    integer    refreshes = 0, errors = 0;
    always @(posedge clk) begin
        if (wrote) begin
            refreshes = refreshes + 1;
            if (dut.rnd === last_rnd) begin errors = errors + 1; $display("FAIL: mask reused"); end
        end
        wrote    = rst_n && dut.s_we && dut.rnd_valid;
        last_rnd = dut.rnd;
    end

    reg [31:0] vec [0:131071];
    integer    p, i, mode, len, out_len, cases = 0, bad, clear = 0;
    reg [31:0] v, v1, mask, r;

    task wait_out;
        begin
            i = 0; v = 0;
            while (!v[1] && i < 5000) begin
                xfer(0, 8'h04, 0, v);
                if (waited != 0) errors = errors + 1;    // STATUS never waits
                i = i + 1;
            end
            if (!v[0] || !v[1] || !v[2] || !v[4]) begin $display("FAIL: status %h", v); $finish; end
        end
    endtask

    initial begin
        $readmemh("kat/sha3/sweep.mem", vec);
        repeat (3) @(negedge clk);
        rst_n = 1;
        // Without a seed: error, no hang, no output
        wr(8'h08, 0); wr(8'h14, 3); wr(8'h0C, 32'h00636261);
        xfer(0, 8'h04, 0, v);
        if (v[4:0] !== 5'b01001) begin errors = errors + 1; $display("FAIL: unseeded status %h", v); end
        xfer(0, 8'h10, 0, v);
        if (v !== 0) errors = errors + 1;
        xfer(0, 8'h30, 0, v);                       // no random words either
        if (v !== 0) begin errors = errors + 1; $display("FAIL: unseeded RANDOM %h", v); end
        // Software clear removes the error
        wr(8'h00, 4);
        xfer(0, 8'h04, 0, v);
        if (v[3:0] !== 4'b0000) begin errors = errors + 1; $display("FAIL: status %h while clearing", v); end
        for (i = 0; i < 200 && !v[0]; i = i + 1) xfer(0, 8'h04, 0, v);
        if (v[4:0] !== 5'b00001) begin errors = errors + 1; $display("FAIL: status %h after clear", v); end
        for (i = 0; i < 5; i = i + 1) wr(8'h2C, $random);
        xfer(0, 8'h30, 0, v);
        for (i = 0; i < 64; i = i + 1) begin
            v1 = v;
            xfer(0, 8'h30, 0, v);
            if (v === v1 || ^v === 1'bx) begin errors = errors + 1; $display("FAIL: RANDOM repeats %h", v); end
        end

        p = 0;
        while (vec[p] !== 32'hffffffff && vec[p] !== 32'hxxxxxxxx) begin
            mode = vec[p]; len = vec[p+1]; out_len = vec[p+2];
            p = p + 3;
`ifndef VERILATOR
            // Long messages take minutes in Icarus; Verilator runs them all
            while (len > 600) begin
                p = p + (len + 3) / 4 + (out_len + 3) / 4;
                mode = vec[p]; len = vec[p+1]; out_len = vec[p+2];
                p = p + 3;
            end
`endif
            // Abandoned messages must not disturb the next one
            if (cases % 8 == 3) begin wr(8'h08, 1); wr(8'h14, 100); wr(8'h20, $random); wr(8'h0C, $random); end
            if (cases % 4 == 1) xfer(0, 8'h30, 0, v);   // between messages, too
            if (cases % 8 == 5) begin wr(8'h14, 0); wr(8'h20, $random); wr(8'h00, 4); end
            wr(8'h08, mode);
            wr(8'h14, len);
            for (i = 0; i < (len + 3) / 4; i = i + 1) begin
                r = cases[0] ? $random : 32'h0;
                if (cases[0]) wr(8'h20, r);
                wr(8'h0C, vec[p+i] ^ r);
            end
            p = p + (len + 3) / 4;
            if (!cases[0]) begin
                wr(8'h00, 1);
                wait_out;
                wr(8'h18, out_len);
                wr(8'h00, 2);
                wait_out;
            end
            bad = 0;
            for (i = 0; i < (out_len + 3) / 4; i = i + 1) begin
                if (cases[0]) begin
                    xfer(0, 8'h24, 0, v);
                    xfer(0, 8'h28, 0, v1);
                    if (v == vec[p+i] || v1 == vec[p+i]) clear = clear + 1;
                    v = v ^ v1;
                end else xfer(0, 8'h10, 0, v);
                mask = (4*i + 4 <= out_len) ? 32'hffffffff : (32'h1 << (8 * (out_len % 4))) - 32'h1;
                if ((v & mask) !== vec[p+i]) bad = bad + 1;
            end
            p = p + (out_len + 3) / 4;
            if (bad != 0) begin
                errors = errors + 1;
                $display("FAIL: case %0d mode %0d, %0d message bytes, %0d output bytes: %0d words differ",
                         cases, mode, len, out_len, bad);
            end
            cases = cases + 1;
        end
        // Erasing leaves no output behind
        wr(8'h00, 4);
        xfer(0, 8'h10, 0, v);
        if (v !== 0) errors = errors + 1;
        if (clear != 0 || refreshes < 1000) errors = errors + 1;
        if (errors == 0 && cases > 0) $display("PASS: %0d masked SHA-3/SHAKE cases", cases);
        else                          $display("FAIL: %0d errors in %0d cases", errors, cases);
        $finish;
    end
endmodule
`default_nettype wire
