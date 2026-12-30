// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_se_spi;
    logic clk=0, rst_n=0, enable=0, cs_n=1, sck=0, mosi=0;
    logic rx_ready=0, tx_valid=0, tx_last=0, reject=0;
    logic [7:0] tx_data=0;
    wire miso, miso_oe, rx_valid, rx_last, tx_ready;
    wire [7:0] rx_kind, rx_data;
    wire [12:0] rx_length;
    quarc_se_spi dut (.*);
    always #20 clk=!clk;
    logic mode3, host;
    logic [7:0] captured;
    integer half_period;
    always @(posedge clk) begin
        #0.01;
        if ((!enable || !rst_n || cs_n) && (miso || miso_oe)) $fatal(1,"MISO isolation");
        if (!rx_valid && {rx_kind,rx_data,rx_length,rx_last} !== 0) $fatal(1,"RX isolation");
        if (rx_valid && !cs_n && dut.status != 8'h11 && dut.active)
            $fatal(1,"partial request");
    end

    task automatic select_spi;
        sck=mode3;
        #327;
        cs_n=0;
        #319;
    endtask
    task automatic deselect_spi;
        cs_n=1;
        #363;
        if (miso_oe || miso) $fatal(1,"bus not released");
    endtask
    task automatic bit_io(input logic d, input logic expected);
        if (mode3) sck=0;
        mosi=d;
        #(half_period);
        captured={captured[6:0],miso};
        if (miso_oe!==1 || (!host && miso!==expected))
            $fatal(1,"mode3=%b MISO %b expected %b at %t",mode3,miso,expected,$time);
        sck=1;
        #(half_period);
        if (!mode3) sck=0;
    endtask
    task automatic exchange(input logic [7:0] d, input logic [7:0] expected);
        for (int i=7;i>=0;i--) bit_io(d[i],expected[i]);
    endtask
    task automatic header(input logic [7:0] op,input logic [15:0] size,
                          input logic [7:0] status,input logic [15:0] reply);
        select_spi();
        exchange(op,status);
        exchange(size[15:8],reply[15:8]);
        exchange(size[7:0],reply[7:0]);
    endtask
    task automatic poll(input logic [7:0] status,input logic [15:0] size);
        header('h10,0,status,size);
        deselect_spi();
    endtask
    task automatic malformed_frame(input logic [7:0] op,input logic [15:0] size,
                                   input int bytes,input int extra);
        header(op,size,'h1f,0);
        for (int i=0;i<bytes;i++) exchange(i[7:0],0);
        repeat (extra) bit_io(0,0);
        deselect_spi();
        if (rx_valid || tx_ready) $fatal(1,"malformed request delivered");
        poll('h1f,0);
    endtask
    task automatic request(input logic [7:0] op,input logic [15:0] size,input logic [7:0] status);
        header(op,size,status,0);
        for (int i=0;i<size;i++) begin
            if (i==3) #2371;
            exchange(i[7:0],0);
        end
        if (rx_valid) $fatal(1,"delivered before deselect");
        deselect_spi();
        poll('h11,0);
        for (int i=0;i<size;i++) begin
            @(negedge clk);
            if (i%7==0) repeat (3) @(negedge clk);
            if (rx_valid!==1 || rx_data!==i[7:0] || rx_kind!==op ||
                rx_length!==size[12:0] || rx_last!==(i==size-1))
                $fatal(1,"wrong RX at %0d",i);
            rx_ready=1;
            @(negedge clk); rx_ready=0;
        end
        if (!tx_ready || rx_valid) $fatal(1,"turnaround");
    endtask
    task automatic respond(input int bytes,input logic terminate=1);
        for (int i=0;i<bytes;i++) begin
            @(negedge clk);
            if (!tx_ready) $fatal(1,"TX not ready");
            tx_valid=1; tx_last=terminate && i==bytes-1; tx_data=i[7:0]^8'ha5;
            @(negedge clk); tx_valid=0; tx_last=0;
        end
    endtask
    // A public byte fixture for the Python adapter. No channel credentials.
    task automatic host_loop;
        integer n, size, reply;
        logic [7:0] frame [0:5263], value;
        mode3=0;
        half_period=250;
        while ($fscanf(32'h8000_0000,"%d",n)==1) begin
            if (n<3 || n>5264) $fatal(1,"host frame size");
            for (int i=0;i<n;i++) begin
                if ($fscanf(32'h8000_0000,"%h",value)!=1) $fatal(1,"host input");
                frame[i]=value;
            end
            select_spi();
            for (int i=0;i<n;i++) begin
                exchange(frame[i],0);
                $write("%02x",captured);
            end
            deselect_spi();
            if (rx_valid) begin
                size=rx_length;
                case (rx_kind)
                    'h11: reply=1184;
                    'h12: reply=40;
                    'h13: reply=3337;
                    'h14: reply=1;
                    'h15: reply=size;
                    default: $fatal(1,"host opcode");
                endcase
                @(negedge clk);
                rx_ready=1;
                for (int i=0;i<size;i++) begin
                    if (!rx_valid || rx_data!==i[7:0] || rx_last!==(i==size-1))
                        $fatal(1,"host payload mismatch");
                    @(negedge clk);
                end
                rx_ready=0;
                if (reply==1) begin
                    tx_valid=1; tx_last=1; tx_data=0;
                    @(negedge clk); tx_valid=0; tx_last=0;
                end else respond(reply);
            end
            $display("");
            $fflush();
        end
        $finish;
    endtask
    initial begin
        repeat (4) @(negedge clk);
        rst_n=1; enable=1;
        host=$test$plusargs("host");
        if (host) host_loop();
        for (int mode=0;mode<2;mode++) begin
            mode3=mode[0];
            half_period=mode3 ? 253 : 250;
            poll('h10,0);
            select_spi(); bit_io(0,0); deselect_spi();
            malformed_frame('h21,32,32,0); // wrong version
            malformed_frame('h16,1,1,0);   // unknown type
            malformed_frame('h14,16,15,7);
            malformed_frame('h14,16,16,1);
            malformed_frame('h14,16,17,0);
            malformed_frame('h14,0,0,0);
            malformed_frame('h15,4125,0,0);
            malformed_frame('h15,16'hffff,0,0);
            request('h14,16,'h1f);
            // Snapshot stays busy even when the response arrives mid-frame.
            select_spi(); exchange('h10,'h11);
            respond(3);
            exchange(0,0); exchange(0,0); deselect_spi();
            poll('h12,3);
            header('h1f,0,'h12,3); exchange(0,'ha5); deselect_spi();
            header('h1f,0,'h12,3);
            exchange(0,'ha5); exchange(0,'ha4); exchange(0,'ha7);
            exchange(0,0); deselect_spi(); // excess clocks must not consume
            header('h1f,0,'h12,3);
            exchange(0,'ha5); exchange(0,'ha4); exchange(0,'ha7);
            deselect_spi();
            poll('h10,0);
            request('h11,32,'h10);
            reject=1; @(negedge clk); reject=0;
            poll('h1e,0);
            header('h1f,0,'h1e,0); deselect_spi();
            header('h14,16,'h10,0);
            exchange(1,0);
            rst_n=0; #411; rst_n=1; #411;
            if (miso_oe || rx_valid) $fatal(1,"reset rejoined frame");
            deselect_spi(); poll('h10,0);
            request('h15,28,'h10);
            respond(1);
            header('h1f,0,'h12,1);
            enable=0; #1;
            if (miso_oe || miso || rx_valid || tx_ready) $fatal(1,"revocation");
            #409; enable=1; #409;
            if (miso_oe) $fatal(1,"rejoined revoked frame");
            deselect_spi(); poll('h10,0);
        end
        request('h12,1088,'h10);
        respond(5261,0); // overflow must discard the entire response
        header('h1f,0,'h1e,0); deselect_spi();
        request('h13,5261,'h10);
        respond(3337);
        header('h1f,0,'h12,3337);
        for (int i=0;i<3337;i++) exchange(0,i[7:0]^8'ha5);
        deselect_spi(); poll('h10,0);
        $display("PASS SE SPI modes 0/3, framing, backpressure, retries, revocation and maximum proof");
        $finish;
    end
    initial #100_000_000 $fatal(1,"SPI timeout");
endmodule
`default_nettype wire
