// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_rot_nor;
    logic clk=0, cold=0, req=0, wr=0, repair=0;
    logic [31:0] addr, data;
    wire idle, done, fault, cs, sck, mosi;
    wire [31:0] readback;
    wire miso;
    logic grant=1, abort_req=0;
    always #20 clk=!clk;
`ifdef ROT_MAPPED
    localparam integer AddrBits=12;
    quarc_rot_nor_storage storage (
`else
    localparam integer AddrBits=10;
    quarc_rot_nor_storage #(.AddrBits(AddrBits), .SpiTimeoutBits(11)) storage (
`endif
        .clk_i(clk), .cold_ni(cold), .rst_ni(1'b1), .abort_i(abort_req),
        .grant_i(grant), .repair_i(repair), .req_i(req), .write_i(wr),
        .addr_i(addr), .wdata_i(data), .idle_o(idle), .done_o(done), .error_o(fault),
        .rdata_o(readback), .cs_no(cs), .sck_o(sck), .mosi_o(mosi), .miso_i(miso)
    );

    localparam integer BaseB=(1<<AddrBits)+2;
    localparam integer Stride=(1<<AddrBits)+1024;
    localparam integer A=2*Stride, B=A+1024;
    rot_nor_device #(.A(A)) device (.cold(cold), .abort_read(1'b0), .cs(cs), .sck(sck), .mosi(mosi), .miso(miso));
    // A reply to a write means the device has finished, not merely accepted it.
    always @(posedge clk) if (cold && done && wr && device.busy!=0) $fatal(1,"reply before durable write");
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic restart;
        cold=0; req=0; wr=0; device.cut=0; device.event_seen=0;
        repeat(3) tick(); cold=1;
        while (!idle) tick();
    endtask
    task automatic access(input bit write_cmd, input integer a, input logic [31:0] d,
                          input bit expect_fault);
        req=1; wr=write_cmd; addr=a; data=d;
        tick();
        while (!done && !fault && !device.event_seen) tick();
        if (!device.event_seen) begin
            if (fault!==expect_fault || (!write_cmd && !fault && readback!==d))
                $fatal(1,"address %d expected %h got %h fault %b",a,d,readback,fault);
            tick(); req=0; wr=0;
        end
    endtask
    task automatic stage(input bit target_b);
        integer base;
        base=target_b ? BaseB : 1;
        device.mem[target_b ? Stride+1024 : 1024]=0;
        access(1,base,0,0);
        if (device.mem[target_b ? Stride+1024 : 1024]!=='1) $fatal(1,"second sector not erased");
        access(1,base+1,32'h12345678,0);
        access(1,base,1,0);
        access(0,base+1,32'h12345678,0);
    endtask
    function automatic [31:0] record(input logic [15:0] gen);
        record={gen,~gen};
    endfunction
    initial begin
        for (integer side=0;side<2;side++) begin
            for (integer k=0;k<=4;k++) begin
                device.mem[A]=record(2); device.mem[B]=record(side ? 3 : 1);
                restart(); access(0,0,side+1,0); stage(!side);
                device.cut=k; access(1,0,2-side,0);
                if (device.mem[side ? B : A]!==record(side ? 3 : 2)) $fatal(1,"lost old record");
                restart(); access(0,0,k==0 || k==4 ? 2-side : side+1,0);
            end
        end
        $display("PASS: SPI multi-sector installation, both switches and 8 interrupted publications");
        device.mem[A]=record(2); device.mem[B]=record(9);
        restart(); access(0,0,0,0);
        device.mem[A]='1; device.mem[B]='1; repair=1;
        restart(); access(0,0,0,0); access(1,BaseB,0,1); repair=0;
        device.mem[A]=record(65534); device.mem[B]=record(65535);
        restart(); access(0,0,2,0); access(1,1,0,1);
        device.mem[A]=record(0); device.mem[B]='1;
        restart(); access(0,0,1,0); device.refuse=1; access(1,BaseB,0,1); device.refuse=0;
        restart(); access(0,0,1,0); stage(1); device.drop=1; access(1,0,2,1); device.drop=0;
        restart(); access(0,0,1,0);
        // Revoke between the first and second sector erase commands.
        restart(); access(0,0,1,0); device.mem[Stride]=0; device.mem[Stride+1024]=0;
        req=1; wr=1; addr=BaseB; data=0;
        while (device.mem[Stride]!=='1) tick();
        grant=0; repeat(12) tick();
        if (!fault || !cs || device.mem[Stride+1024]!==0) $fatal(1,"erase continued after revocation");
        grant=1;
        // Abort at the same point, then withdraw only the repair permission.
        restart(); access(0,0,1,0); device.mem[Stride]=0; device.mem[Stride+1024]=0;
        req=1; wr=1; addr=BaseB; data=0;
        while (device.mem[Stride]!=='1) tick();
        device.abort_cut=1; abort_req=1; #1;
        if (!cs || sck || done || fault) $fatal(1,"abort did not release the device");
        repeat(12) tick(); req=0; wr=0;
        if (device.mem[Stride+1024]!==0) $fatal(1,"erase continued after abort");
        abort_req=0; device.abort_cut=0; while (!idle) tick();
        access(0,0,1,0);
        repair=1; restart(); access(0,0,1,0); device.mem[Stride]=0; device.mem[Stride+1024]=0;
        req=1; wr=1; addr=BaseB; data=0;
        while (device.mem[Stride]!=='1) tick();
        repair=0; repeat(12) tick();
        if (!fault || !cs || device.mem[Stride+1024]!==0) $fatal(1,"erase continued after repair loss");
`ifndef ROT_MAPPED
        restart(); device.stuck=1; access(0,0,0,1);
        $display("PASS: busy timeout");
`endif
        $display("PASS: conflicting records, blank media, exhaustion, denied enable, dropped write, revocation and abort");
        $finish;
    end
    initial #10000000 $fatal(1,"NOR timeout");
endmodule
`default_nettype wire
