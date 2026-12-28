// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_ulx3s_entropy;
    logic clk = 0;
    wire tx;
    wire [2:0] led;
    ulx3s_entropy dut (.clk_25mhz(clk), .uart_tx(tx), .led);
    always #5 clk = !clk;
    integer cycles = 0, count = 0, samples, frames;
    logic [1:0] history = 0;
    logic [7:0] octet;
    always @(posedge clk) begin
        cycles <= cycles + 1;
        history <= {history[0],dut.noise};
        if (cycles > 350000 || led[2]) $fatal(1,"capture timeout or overrun");
        if (cycles != 0 && cycles % 64 == 0 && count < 4096) begin
            $fwrite(samples,"%c",{7'b0,history[1]});
            count <= count + 1;
        end
    end
    initial begin
        samples = $fopen("build/entropy-expected.bin","wb");
        frames = $fopen("build/entropy-uart.bin","wb");
        if (!samples || !frames) $fatal(1,"capture files");
        // Third full window contains a stuck source. It must remain visible.
        wait(count == 2048);
        force dut.noise = 0;
        wait(count == 3072);
        release dut.noise;
    end
    initial begin
        wait(dut.active);
        repeat (4*140) begin
            @(negedge tx);
            repeat (12) @(negedge clk);
            if (tx !== 0) $fatal(1,"start bit");
            for (integer n=0;n<8;n++) begin
                repeat (25) @(negedge clk);
                octet[n] = tx;
            end
            repeat (25) @(negedge clk);
            if (tx !== 1) $fatal(1,"stop bit");
            $fwrite(frames,"%c",octet);
        end
        if (count != 4096 || dut.number != 4) $fatal(1,"incomplete capture");
        $fclose(samples);
        $fclose(frames);
        $display("PASS 4 raw entropy frames decoded at 1 Mbaud");
        $finish;
    end
endmodule
`default_nettype wire
