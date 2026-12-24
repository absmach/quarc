// tb_sha3_sweep.sv - SHA-3/SHAKE lengths around block edges and buffer limits
//
// Vectors come from scripts/gen_sha3_sweep.py (Python hashlib). Buffer sizes
// match the SoC and the BeagleV-Fire cape.

`timescale 1ns/1ps

module tb_sha3_sweep;

    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg         rst_n = 1'b0, bus_req = 1'b0, bus_we = 1'b0;
    reg  [7:0]  bus_addr = 8'h0;
    reg  [31:0] bus_wdata = 32'h0;
    wire [31:0] bus_rdata;
    wire        perm_req, perm_done;
    wire [1599:0] perm_state_in, perm_state_out;

    sha3 #(.OUT_MAX(1024), .MSG_MAX(2560)) dut (
        .clk(clk), .rst_n(rst_n), .bus_req(bus_req), .bus_we(bus_we),
        .bus_addr(bus_addr), .bus_wdata(bus_wdata), .bus_rdata(bus_rdata),
        .bus_ack(), .irq_done(),
        .perm_req(perm_req), .perm_state_in(perm_state_in),
        .perm_done(perm_done), .perm_state_out(perm_state_out)
    );

    keccak_engine u_keccak (
        .clk(clk), .rst_n(rst_n),
        .c0_req(perm_req), .c0_state_in(perm_state_in),
        .c0_done(perm_done), .c0_state_out(perm_state_out),
        .c1_req(1'b0), .c1_state_in(1600'b0), .c1_done(), .c1_state_out()
    );

    task bus_write(input [7:0] addr, input [31:0] data);
        begin
            @(negedge clk);
            bus_req = 1'b1; bus_we = 1'b1; bus_addr = addr; bus_wdata = data;
            @(negedge clk);
            bus_req = 1'b0; bus_we = 1'b0;
        end
    endtask

    task bus_read(input [7:0] addr, output [31:0] val);
        begin
            @(negedge clk);
            bus_req = 1'b1; bus_we = 1'b0; bus_addr = addr;
            @(negedge clk);
            val = bus_rdata;
            bus_req = 1'b0;
        end
    endtask

    task wait_status(input integer bit_idx);
        reg [31:0] st;
        integer    n;
        begin
            st = 32'h0;
            n  = 0;
            while (!st[bit_idx] && n < 20000) begin
                bus_read(8'h04, st);
                n = n + 1;
            end
            if (!st[bit_idx]) begin
                $display("FAIL: timeout on STATUS[%0d]", bit_idx);
                $finish;
            end
        end
    endtask

    reg [31:0] vec [0:131071];
    integer    p, i, mode, len, out_len, cases, failures, bad;
    reg [31:0] val, mask;

    initial begin
        $readmemh("kat/sha3/sweep.mem", vec);
        p = 0; cases = 0; failures = 0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        while (vec[p] !== 32'hffffffff && vec[p] !== 32'hxxxxxxxx) begin
            mode = vec[p]; len = vec[p+1]; out_len = vec[p+2];
            p = p + 3;
            bus_write(8'h08, mode);
            bus_write(8'h14, len);
            for (i = 0; i < (len + 3) / 4; i = i + 1) bus_write(8'h0C, vec[p+i]);
            p = p + (len + 3) / 4;
            bus_write(8'h00, 32'h1);
            wait_status(1);
            bus_write(8'h18, out_len);
            bus_write(8'h00, 32'h2);
            wait_status(2);
            bad = 0;
            for (i = 0; i < (out_len + 3) / 4; i = i + 1) begin
                bus_read(8'h10, val);
                mask = (4*i + 4 <= out_len) ? 32'hffffffff : (32'h1 << (8 * (out_len % 4))) - 32'h1;
                if ((val & mask) !== vec[p+i]) bad = bad + 1;
            end
            p = p + (out_len + 3) / 4;
            if (bad != 0) begin
                failures = failures + 1;
                $display("FAIL: mode %0d, %0d message bytes, %0d output bytes: %0d words differ",
                         mode, len, out_len, bad);
            end
            cases = cases + 1;
        end
        if (failures == 0 && cases > 0)
            $display("PASS: %0d SHA-3/SHAKE sweep cases", cases);
        else
            $display("FAIL: %0d of %0d sweep cases", failures, cases);
        $finish;
    end

endmodule
