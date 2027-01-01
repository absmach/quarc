// UART framing, divisor, overflow and a read on the cycle a byte arrives.
`timescale 1ns/1ps
`default_nettype none
module tb_uart;
    logic clk=0, rst_n=0, req=0, we=0, rx=1;
    always #5 clk = !clk;
    logic [7:0] addr=0;
    logic [31:0] wdata=0, v;
    wire [31:0] rdata;
    wire ack, irq, tx;
    uart #(.CLK_FREQ(1600), .BAUD_RATE(100)) dut (.clk, .rst_n, .bus_req(req), .bus_we(we),
        .bus_addr(addr), .bus_wdata(wdata), .bus_rdata(rdata), .bus_ack(ack),
        .uart_tx(tx), .uart_rx(rx), .irq_rx(irq));
    integer div=16;
    task bus(input w, input [7:0] a, input [31:0] d);
        begin
            req=1; we=w; addr=a; wdata=d; #1;
            if (!ack) $fatal(1,"no acknowledge");
            @(negedge clk);
            req=0; we=0; addr=8'hff; #1; v=rdata;
        end
    endtask
    task read_is(input [7:0] a, input [31:0] d);
        begin bus(0,a,0); if (v !== d) $fatal(1,"reg %h is %h, expected %h",a,v,d); end
    endtask
    task send(input [7:0] c, input logic stop);
        integer i;
        begin
            rx=0; repeat (div) @(negedge clk);
            for (i=0;i<8;i=i+1) begin rx=c[i]; repeat (div) @(negedge clk); end
            rx=stop; repeat (div) @(negedge clk);
            rx=1;
        end
    endtask
    task transmit(input [7:0] c);
        integer i;
        begin
            bus(1,0,{24'hffffff,c});
            bus(1,0,8'h00);              // dropped while busy
            read_is(4,1);
            repeat (div/2-4) @(negedge clk);
            if (tx !== 0) $fatal(1,"start bit");
            for (i=0;i<8;i=i+1) begin
                repeat (div) @(negedge clk);
                if (tx !== c[i]) $fatal(1,"data bit %0d of %h",i,c);
            end
            repeat (div) @(negedge clk);
            if (tx !== 1) $fatal(1,"stop bit");
            repeat (div) @(negedge clk);
            read_is(4,0);
            repeat (2*div) @(negedge clk) if (tx !== 1) $fatal(1,"line not idle");
        end
    endtask
    integer k, hits=0;
    initial begin
        repeat (2) @(negedge clk);
        if (tx !== 1) $fatal(1,"line not idle in reset");
        rst_n=1;
        read_is(4,0); read_is(8,0); read_is(12,16);
        if (irq || !tx) $fatal(1,"reset state");
        transmit(8'h5a); transmit(8'hff); transmit(8'h00);
        send(8'ha6,1); if (!irq) $fatal(1,"no receive interrupt");
        read_is(4,2); read_is(8,8'ha6); if (irq) $fatal(1,"interrupt after read");
        read_is(4,0);
        // A short glitch and a bad stop bit deliver nothing.
        rx=0; repeat (div/4) @(negedge clk); rx=1; repeat (12*div) @(negedge clk);
        read_is(4,0);
        send(8'h3c,0); repeat (12*div) @(negedge clk); read_is(4,0);
        send(8'h3c,1); read_is(8,8'h3c);
        div=6; bus(1,12,6); read_is(12,6);
        transmit(8'hc3); send(8'h81,1); repeat (4) @(negedge clk); read_is(8,8'h81);
        div=16; bus(1,12,16);
        // Every read position around the arrival of a second byte returns
        // the first byte and then the second. Neither is lost or repeated.
        for (k=0;k<24;k=k+1) begin
            send(8'h11+k[7:0],1); if (!irq) $fatal(1,"first byte");
            fork
                send(8'h91+k[7:0],1);
                begin
                    repeat (9*div+k) @(negedge clk);
                    req=1; we=0; addr=8; #1;
                    if (dut.rx_busy && dut.rx_phase == 9 && dut.rx_baud_cnt == 0) hits=hits+1;
                    @(negedge clk); req=0; addr=8'hff; #1;
                    v=rdata;
                end
            join
            repeat (4) @(negedge clk);
            if (v == 8'h11+k) begin
                if (!irq) $fatal(1,"second byte missing at %0d",k);
                read_is(4,2); read_is(8,8'h91+k);
            end else begin
                // The read came after the overwrite, which must be reported.
                if (v != 8'h91+k || !hits || irq) $fatal(1,"read %h at offset %0d",v,k);
                read_is(4,4);
                rst_n=0; @(negedge clk); rst_n=1;
            end
            if (irq) $fatal(1,"byte delivered twice");
        end
        if (hits != 1) $fatal(1,"arrival cycle not covered");
        send(8'h01,1); send(8'h02,1); read_is(4,6); read_is(8,2); read_is(4,4);
        $display("PASS: UART framing, overflow and read on arrival");
        $finish;
    end
    initial #2000000 $fatal(1,"TIMEOUT");
endmodule
`default_nettype wire
