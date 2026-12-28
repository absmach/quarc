// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_ulx3s_managed_kem;
    logic clk = 0, miso = 0;
    wire cs_n, sck, mosi;
    wire [2:0] led;
    always #20 clk = !clk;
    ulx3s_managed_kem dut (.clk_25mhz(clk), .led, .fram_cs_n(cs_n), .fram_sck(sck),
                      .fram_mosi(mosi), .fram_miso(miso));
    // Independent byte-level FM25V02A model. This fixture always publishes
    // bank B first. Decode only SPI pins, without using internal addresses.
    logic [7:0] mem[0:4367], opcode, shift;
    logic [15:0] base;
    logic wel = 1, rebooted = 0, rejected = 0, rma_reset = 0;
    integer bits = 0, writes = 0, reads = 0, burns = 0;
    initial #80000000 $fatal(1,"TIMEOUT phase %d",dut.phase);
    always @(negedge cs_n) begin
        if (sck !== 0 || dut.elapsed < 8192) $fatal(1,"memory startup");
        bits = 0;
        base = 0;
        opcode = 0;
    end
    always @(posedge sck) if (!cs_n) begin
        shift = {shift[6:0],mosi};
        bits = bits + 1;
        if (bits == 8) opcode = shift;
        if (bits == 16) base[15:8] = shift;
        if (bits == 24) begin
            base[7:0] = shift;
            if (base < 16'h4000 || base > 16'h5100 || base[3:0] != 0)
                $fatal(1,"address %h",base);
            if (opcode == 2 && int'(base) != 16384+16*writes) $fatal(1,"write order");
            if (opcode == 3 && int'(base) != 16384+16*(reads%273)) $fatal(1,"read order");
        end
        if (bits > 24 && bits%8 == 0 && opcode == 2) begin
            if (!wel || rebooted) $fatal(1,"unexpected write");
            mem[int'(base)-16384+(bits-32)/8] = shift;
        end
    end
    always @(negedge sck) if (!cs_n) begin
        miso = 0;
        if (opcode == 5 && bits == 14) miso = wel;
        if (opcode == 3 && bits >= 24 && bits < 152)
            miso = mem[int'(base)-16384+(bits-24)/8][7-bits%8] ^
                   ($test$plusargs("corrupt") && rebooted && base == 16'h5100 && bits == 24);
    end
    always @(posedge cs_n) if (bits != 0) begin
        case (opcode)
            4,6: wel = opcode == 6;
            5: if (bits != 16) $fatal(1,"status");
            2: begin writes = writes+1; wel = 0; end
            3: reads = reads+1;
            default: $fatal(1,"SPI command");
        endcase
    end
    always @(posedge clk) begin
        if (dut.error && rebooted && reads == 546 && !dut.usable) rejected <= 1;
        if (!dut.por_n && reads == 546) rma_reset <= 1;
        if (dut.start && dut.program_word && dut.slot == 41 &&
            (!rma_reset || !dut.policy_ready || dut.policy_state != 3 || !dut.wipe_req))
            $fatal(1,"premature terminal write");
        if (!dut.por_n && writes == 273) rebooted <= 1;
        if (dut.start && dut.program_word) burns <= burns + 1;
        if (led == 4 || led == 2) begin
            if (writes != 273 || reads != 546 || !rebooted) $fatal(1,"media %d %d",writes,reads);
            if ($test$plusargs("corrupt")) begin
                if (!rejected || led != 4 || burns != 11 || dut.lifecycle_state != 2 || dut.valid)
                    $fatal(1,"bad tag accepted");
            end else if (!rma_reset || led != 2 || burns != 12 || dut.lifecycle_state != 3 ||
                         dut.wipe_req || dut.cells[41] !== {~32'h52455631,32'h52455631})
                $fatal(1,"incomplete RMA, burns %d state %d",burns,dut.lifecycle_state);
            $display("PASS managed ULX3S corrupt=%d cycles=%d",$test$plusargs("corrupt"),dut.elapsed);
            $finish;
        end
    end
endmodule
`default_nettype wire
