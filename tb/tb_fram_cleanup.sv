// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_fram_cleanup;
    logic clk=0, cold_n=0, rst_n=0, wipe_all=1;
    wire wipe_done, ready, storage_fault, fram_cs_n, fram_sck, fram_mosi;
    logic fram_miso=0, wel=0, stale=0, released=0;
    wire saved;
    logic [7:0] opcode;
    integer bits=0, completed=0;
    always #5 clk=!clk;
    initial #20000000 $fatal(1,"cleanup timeout");

    quarc_fram_kue dut (
        .clk, .cold_n, .rst_n, .wipe_all, .retain_grant(1'b1),
        .wipe_done, .ready, .saved, .storage_fault, .fram_cs_n, .fram_sck, .fram_mosi, .fram_miso,
        .request(1'b0), .ct_full(1'b0), .operation(3'b0), .done(1'b0), .clean(1'b1),
        .abort_op(1'b0), .pair_valid(1'b0), .key_ready(1'b0), .pair0(0), .pair1(0),
        .entropy_valid(1'b1), .entropy_fail(1'b0), .entropy_word(32'h12345678), .engine_ready(1'b1)
    );
    // Model WEL and zero read data. The board bench checks every SPI byte.
    always @(negedge fram_cs_n) bits=0;
    always @(posedge fram_sck) if (!fram_cs_n) begin
        if (bits<8) opcode={opcode[6:0],fram_mosi};
        bits++;
    end
    always @(negedge fram_sck) fram_miso = (opcode==5 && bits==14 && wel) ||
                                             (stale && opcode==3 && bits==100);
    always @(posedge fram_cs_n) if (bits>=8) begin
        if (opcode==6) wel=1;
        if (opcode==4 || opcode==2) wel=0;
    end
    always @(posedge clk) begin
        if (!cold_n) completed <= 0;
        else begin
            if (dut.port_done) completed <= completed+1;
            if (dut.anchor_ack || saved || dut.high_water !== 0) $fatal(1,"anchor without a key");
            if (dut.media_done && !released) $fatal(1,"sweep reply reached the key controller");
            if (!released && ((storage_fault && !stale) || ready || dut.root_valid ||
                              (wipe_done && completed!=1092)))
                $fatal(1,"premature release or media fault");
        end
    end
    initial begin
        repeat (3) @(negedge clk);
        cold_n=1;
        // Interrupt a zero write, then cut power during verification.
        wait (completed==310 && opcode==2 && bits==64);
        @(negedge clk); cold_n=0;
        repeat (3) @(negedge clk); cold_n=1;
        wait (completed==1089 && opcode==3 && bits==64);
        @(negedge clk); cold_n=0;
        repeat (3) @(negedge clk); cold_n=1;
        // A warm reset and withdrawal of the request cannot cancel an
        // accepted sweep or authorize new wrapping key acquisition.
        wait (completed==100);
        @(negedge clk); rst_n=1; wipe_all=0;
        wait (completed==800);
        @(negedge clk); rst_n=0; wipe_all=1;
        wait (wipe_done);
        repeat (4) @(negedge clk);
        if (!wipe_done || completed!=1092) $fatal(1,"incomplete restart");
        // Release, take a new wrapping key, then erase again from service.
        released=1; rst_n=1; wipe_all=0;
        wait (ready);
        repeat (4) @(negedge clk);
        if (!dut.root_valid || dut.root_key === 0 || saved) $fatal(1,"no new wrapping key");
        wipe_all=1;
        #1;
        if (ready) $fatal(1,"ready during erase");
        repeat (2) @(negedge clk);
        if (dut.root_valid || dut.root_key !== 0 || wipe_done) $fatal(1,"wrapping key kept");
        released=0; completed=0;
        // One bit that reads back as set must block completion for good.
        wait (completed==700);
        @(negedge clk); stale=1;
        wait (storage_fault);
        repeat (20) @(negedge clk);
        wipe_all=0;
        repeat (20000) @(negedge clk)
            if (!storage_fault || ready || wipe_done || dut.root_valid) $fatal(1,"fault not held");
        $display("PASS F-RAM cleanup: cold and warm restarts, release, repeat and read-back fault");
        $finish;
    end
endmodule
`default_nettype wire
