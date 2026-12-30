// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_se_peripheral_scrub;
    logic clk=0, por_n=0, hold=1, sha_bad=0, ntt_ack=1, ntt_done=0;
    logic [31:0] ntt_rdata=0;
    wire clean, fault, sha_we, ntt_enable, ntt_req, ntt_we;
    wire [5:0] sha_addr;
    quarc_se_peripheral_scrub dut (.*);
    always #5 clk=!clk;
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic start;
        por_n=0; hold=1; ntt_done=0; ntt_rdata=0;
        tick(); por_n=1; tick();
        if (!ntt_enable || !ntt_req || !ntt_we || !sha_we || sha_addr!=0 || clean || fault)
            $fatal(1,"start");
    endtask
    initial begin
        start();
        ntt_ack=0; tick(); ntt_ack=1;
        hold=0; tick();
        if (!fault || clean || ntt_enable) $fatal(1,"lost acknowledgement");
        start();
        repeat (33) tick();
        hold=0; tick();
        if (clean || sha_we || ntt_enable) $fatal(1,"interruption");
        hold=1; tick();
        for (int i=0;i<128;i++) begin
            if (sha_addr!==i[5:0] || sha_we!==(i<64) || ntt_req!==(i==0))
                $fatal(1,"SHA address %d",i);
            tick();
        end
        repeat (300) begin
            if (ntt_req || fault || clean) $fatal(1,"early readback");
            tick();
        end
        ntt_done=1; tick();
        for (int i=0;i<512;i++) begin
            if (!ntt_req || ntt_we || clean) $fatal(1,"request %d",i);
            tick();
            if (ntt_req || clean) $fatal(1,"response %d",i);
            if (i==511) ntt_rdata=1;
            tick();
        end
        if (!fault || clean || ntt_enable) $fatal(1,"final response");
        $display("PASS peripheral scrub interruption, missing ack, delayed done and final response");
        $finish;
    end
endmodule
`default_nettype wire
