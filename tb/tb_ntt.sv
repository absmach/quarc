// tb_ntt.sv - ML-KEM NTT engine testbench
//
// Loads reference polynomials from kat/, runs forward/inverse NTT and
// basemul through the engine MMIO, and checks each output coefficient.

`timescale 1ns/1ps

module tb_ntt;

    reg clk = 1'b0;
`ifdef QUARC_SE_SKY130
    always #20 clk = ~clk;
`else
    always #5 clk = ~clk;
`endif

    reg        rst_n;
    reg        bus_req, bus_we;
    reg [7:0]  bus_addr;
    reg [31:0] bus_wdata;
    wire [31:0] bus_rdata;
    wire        bus_ack, irq_done;

    ntt dut (
        .clk(clk), .rst_n(rst_n),
        .bus_req(bus_req), .bus_we(bus_we),
        .bus_addr(bus_addr), .bus_wdata(bus_wdata),
        .bus_rdata(bus_rdata), .bus_ack(bus_ack),
        .c_req(1'b0), .c_we(1'b0), .c_addr(8'h0), .c_wdata(32'h0),
        .c_rdata(), .c_ack(), .irq_done(irq_done)
    );

    integer failures = 0;
    reg     burst = 0;
    integer tests    = 0;
    integer k;
    reg [31:0] status;

    reg [11:0] poly_a [0:255];
    reg [11:0] poly_b [0:255];
    reg [11:0] expo   [0:255];
    reg [11:0] got    [0:255];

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
            @(posedge clk);
            @(negedge clk);
`ifdef QUARC_SE_SKY130
            #4; // OpenRAM model settles three ns after the falling edge.
`endif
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
                bus_read(8'h04, st);
                if (st[1] == 1'b1) disable wait_done_body;   // done
                t = t + 1;
            end
            $display("[%0t] FAIL: timeout waiting NTT done", $time);
            failures = failures + 1;
        end
    endtask

    task load_poly;
        integer i;
        begin
            for (i = 0; i < 256; i = i + 1)
                bus_write(8'h08, {20'h0, poly_a[i]});
        end
    endtask

    task load_poly_hi;
        integer i;
        begin
            for (i = 0; i < 256; i = i + 1)
                bus_write(8'h08, {20'h0, poly_b[i]});
        end
    endtask

    task run_op;
        input [2:0] op;
        begin
            bus_write(8'h00, {29'b0, op});                    // set op (go=0)
            bus_write(8'h00, {27'b0, 1'b1, 1'b0, op});         // go [4]
            // Ignored while busy: on the start clock and later. The result
            // and both pointers, which start at zero, must not change.
            bus_req = 1'b1; bus_we = 1'b1; bus_addr = 8'h08; bus_wdata = 32'h5a5;
            @(negedge clk);
            bus_we = 1'b0;
            @(negedge clk);
            bus_req = 1'b0;
            bus_write(8'h08, 32'h123);
            wait_done;
        end
    endtask

    task read_result;
        reg [31:0] v;
        integer i;
        begin
            // Alternate between spaced reads and one read on every clock.
            burst = !burst;
            if (burst) @(negedge clk);
            for (i = 0; i < 256; i = i + 1) begin
                if (!burst) bus_read(8'h08, v);
                else begin
                    bus_req = 1'b1; bus_we = 1'b0; bus_addr = 8'h08;
                    @(negedge clk);
`ifdef QUARC_SE_SKY130
                    #4;
`endif
                    v = bus_rdata;
                end
                got[i] = v[11:0];
            end
            bus_req = 1'b0;
        end
    endtask

    task check_result;
        input [31:0] tag;
        integer i, mism;
        begin
            tests = tests + 1;
            mism = 0;
            for (i = 0; i < 256; i = i + 1) begin
                if (got[i] !== expo[i]) begin
                    if (mism < 5)
                        $display("[%0t] FAIL %0d: coeff %0d got %03x want %03x",
                                 $time, tag, i, got[i], expo[i]);
                    mism = mism + 1;
                end
            end
            if (mism == 0) begin
                $display("[%0t] PASS (%0d): all 256 coefficients match", $time, tag);
            end else begin
                $display("[%0t] FAIL (%0d): %0d/256 coefficients mismatch", $time, tag, mism);
                failures = failures + 1;
            end
        end
    endtask

    initial begin
        $dumpfile("build/tb_ntt.vcd");
        $dumpvars(0, tb_ntt);

        rst_n = 1'b0;
        bus_req = 1'b0; bus_we = 1'b0; bus_addr = 8'h0; bus_wdata = 32'h0;
        repeat (2) @(negedge clk);
        rst_n = 1'b1;
        #1;
        if (irq_done) $fatal(1,"FAIL: done after reset");
        repeat (2) @(negedge clk);
        // Selecting an operation does not start it
        bus_write(8'h00, 32'h3);
        repeat (4) begin
            bus_read(8'h04, status);
            if (status !== 0 || irq_done) $fatal(1,"FAIL: started without go, status %h",status);
        end

        $readmemh("kat/ntt_in1.txt", poly_a);
        $readmemh("kat/ntt_in2.txt", poly_b);
        $readmemh("kat/ntt_fwd1.txt", expo);

        // ---- forward NTT of poly 1
        load_poly;
        run_op(3'd1);
        read_result;
        check_result(1);

        // ---- forward NTT of poly 2
        $readmemh("kat/ntt_in2.txt", poly_a);
        $readmemh("kat/ntt_fwd2.txt", expo);
        load_poly;
        run_op(3'd1);
        read_result;
        check_result(2);

        // ---- inverse NTT of fwd1 should give back poly 1
        $readmemh("kat/ntt_fwd1.txt", poly_a);
        $readmemh("kat/ntt_in1.txt", expo);
        load_poly;
        bus_write(8'h00, 32'h12);
        bus_write(8'h00, 32'h11);      // a start while busy is ignored
        bus_read(8'h04, status);
        if (status !== 1) $fatal(1,"FAIL: not busy, status %h",status);
        wait_done;
        read_result;
        check_result(3);

        // ---- basemul(fwd1, fwd2) -> mul.txt
        $readmemh("kat/ntt_fwd1.txt", poly_a);
        $readmemh("kat/ntt_fwd2.txt", poly_b);
        $readmemh("kat/ntt_mul.txt", expo);
        load_poly;
        load_poly_hi;
        run_op(3'd3);
        read_result;
        check_result(4);

        // ---- wipe clears both polynomials, and the engine works afterwards
        for (k = 0; k < 256; k = k + 1) expo[k] = 12'h0;
        load_poly;
        load_poly_hi;
        run_op(3'd4);
`ifdef QUARC_SE_SKY130
        if ({dut.u_core.gen_bank[0].u_ram.held,
             dut.u_core.gen_bank[1].u_ram.held} !== 0)
            $fatal(1,"NTT output hold register survived wipe");
        for (k=0; k<256; k=k+1)
            if ({dut.u_core.gen_bank[0].u_ram.ram.mem[k],
                 dut.u_core.gen_bank[1].u_ram.ram.mem[k]} !== 0)
                $fatal(1,"NTT physical row %d survived wipe",k);
`endif
        read_result;
        check_result(5);
        read_result;            // the read pointer goes on into polynomial B
        check_result(6);
        $readmemh("kat/ntt_in1.txt", poly_a);
        $readmemh("kat/ntt_fwd1.txt", expo);
        bus_write(8'h00, 32'h0);
        load_poly;
        run_op(3'd1);
        read_result;
        check_result(7);

        $display("------------------------------------------------");
        if (failures == 0)
            $display("PASS: %0d/7 NTT test groups passed", tests);
        else
            $fatal(1,"FAIL: %0d of %0d NTT test groups failed", failures, tests);
        $finish;
    end

endmodule
