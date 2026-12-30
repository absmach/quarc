// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_ulx3s_crypto_fram;
    logic clk = 0, miso = 0;
    wire cs_n, sck, mosi;
    wire [2:0] led;
    always #20 clk = !clk;
    ulx3s_crypto dut (.clk_25mhz(clk), .led, .fram_cs_n(cs_n), .fram_sck(sck),
                      .fram_mosi(mosi), .fram_miso(miso));
    // Independent byte-level FM25V02A model. This fixture always publishes
    // bank B first. Decode only SPI pins, without using internal addresses.
    logic [7:0] mem[0:8735], opcode, shift;
    integer erase_writes = 0, erase_reads = 0, offset;
    logic sweep;
    initial for (int i=0;i<8736;i++) mem[i]=8'ha5;
    function automatic integer block_address(input integer block_num);
        return (block_num < 273 ? 8192 : 16384) + 16*(block_num%273);
    endfunction
    logic [15:0] base;
    logic wel = 1, rebooted = 0;
    integer bits = 0, writes = 0, reads = 0, reports = 0, restores = 0;
    integer root_words = 0;
    wire [255:0] session = dut.soc.u_bus.session0 ^ dut.soc.u_bus.session1;
    logic [255:0] first;
    initial #500000000 $fatal(1,"TIMEOUT phase %d reports %d writes %d reads %d",
                              dut.state,reports,writes,reads);
    always @(negedge cs_n) begin
        if (sck !== 0 || dut.elapsed < 8192) $fatal(1,"memory startup");
        sweep = erase_reads < 546 || !dut.grant;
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
            if (base[3:0] != 0) $fatal(1,"unaligned address");
            if (sweep) begin
                if (opcode == 2 && (erase_writes >= 1092 ||
                    int'(base) != block_address(erase_writes%546))) $fatal(1,"erase address");
                if (opcode == 3 && (erase_reads >= 1092 || erase_writes != (erase_reads/546+1)*546 ||
                    int'(base) != block_address(erase_reads%546))) $fatal(1,"verify address");
            end else begin
                if (opcode == 2 && int'(base) != 16384+16*writes) $fatal(1,"write order");
                if (opcode == 3 && int'(base) != 16384+16*(reads%273)) $fatal(1,"read order");
            end
            offset = int'(base) - (base < 16384 ? 8192 : 16384-4368);
        end
        if (bits > 24 && bits%8 == 0 && opcode == 2) begin
            if (!wel || (!sweep && rebooted && !$test$plusargs("warm_cut"))) $fatal(1,"unexpected write");
            if (sweep && shift !== 0) $fatal(1,"nonzero erase payload");
            mem[offset+(bits-32)/8] = shift;
        end
    end
    always @(negedge sck) if (!cs_n) begin
        miso = 0;
        if (opcode == 5 && bits == 14) miso = wel;
        if (opcode == 3 && bits >= 24 && bits < 152)
            miso = mem[offset+(bits-24)/8][7-bits%8] ^
                   (!sweep && $test$plusargs("corrupt") && rebooted && base == 16'h5100 && bits == 24) ^
                   (!sweep && $test$plusargs("readback_error") && reads == 0 && bits == 24) ^
                   (sweep && $test$plusargs("erase_error") && erase_reads == 1091 && bits == 151);
    end
    always @(posedge cs_n) if (bits != 0) begin
        case (opcode)
            4,6: begin
                if (bits != 8) $fatal(1,"enable length");
                wel = opcode == 6 && (sweep || !$test$plusargs("write_denied"));
            end
            5: if (bits != 16) $fatal(1,"status length");
            2,3: begin
                if (bits != 152) $fatal(1,"block length");
                if (opcode == 2) begin
                    if (sweep) erase_writes++;
                    else writes++;
                    wel = 0;
                end else if (sweep) erase_reads++;
                else reads++;
            end
            default: $fatal(1,"opcode %h",opcode);
        endcase
    end
    always @(posedge clk) begin
        if (dut.fram_clean && (erase_reads != 1092 || dut.storage_fault || dut.grant))
            $fatal(1,"early erase acknowledgement");
        if (erase_reads < 546 && (dut.soc.u_bus.u_kem.slots.root_valid || dut.soc.u_bus.slot_valid))
            $fatal(1,"early key acquisition");
        if (dut.soc.warm_reset_i) rebooted <= 1;
        if (dut.soc.u_bus.u_kem.slots.acquire && dut.soc.u_bus.kem_valid)
            root_words <= root_words+1;
        if (dut.soc.u_bus.u_kem.recovering && dut.soc.u_bus.u_kem.finished)
            restores <= restores+1;
        if (rebooted && $test$plusargs("corrupt") &&
            (dut.soc.u_bus.u_kem.slots.controller.restoring || dut.soc.u_bus.slot_valid))
            $fatal(1,"unauthenticated restore");
        if (dut.enable && dut.ready && dut.write_bus && dut.addr == 12) begin
            if (dut.err || !dut.irq) $fatal(1,"clear");
            if (reports == 0 && (writes != 273 || reads != 273)) $fatal(1,"publication");
            if (reports == 1) begin
                if (!dut.soc.u_bus.session_valid || session == 0 || $isunknown(session))
                    $fatal(1,"no encapsulated session");
                first <= session;
            end
            if (reports == 2 && (!dut.soc.u_bus.session_valid || session !== first))
                $fatal(1,"recovered session mismatch");
            reports <= reports + 1;
        end
    end
    initial if ($test$plusargs("warm_cut")) begin
        // Reset the client partway through the first physical block. The
        // independent SPI engine must finish, without publishing that key.
        wait (!sweep && opcode == 2 && bits == 64);
        @(negedge clk);
        force dut.soc.warm_reset_i = 1;
        @(negedge clk);
        release dut.soc.warm_reset_i;
        if (dut.soc.confirmed) $fatal(1,"boot did not restart");
        wait (dut.soc.confirmed && dut.soc.u_bus.kem_idle);
        repeat (12) @(negedge clk);
        if (!cs_n || wel || writes != 1 || reads != 0 || reports != 0 ||
            dut.soc.u_bus.u_kem.slots.occupied || dut.soc.u_bus.slot_valid ||
            dut.soc.u_bus.u_kem.slots.high_water != 1 || dut.soc.u_bus.session_valid ||
            dut.storage_fault || dut.irq) $fatal(1,"interrupted publication");
        $display("PASS interrupted SPI write drained, key absent, ticket consumed");
        $finish;
    end
    initial begin
        wait (led == 3'b100 || led == 3'b010);
        if ($test$plusargs("write_denied")) begin
            if (led != 4 || reports != 0 || writes != 0 || !dut.storage_fault) $fatal(1,"write denial");
        end else if ($test$plusargs("readback_error")) begin
            if (led != 4 || reports != 0 || writes != 1 || reads != 1 || !dut.storage_fault ||
                dut.soc.u_bus.u_kem.slots.occupied) $fatal(1,"write readback");
        end else if ($test$plusargs("corrupt")) begin
            if (led != 4 || reports != 2 || !rebooted || !dut.storage_fault || restores != 1)
                $fatal(1,"tag corruption");
        end else if ($test$plusargs("erase_error")) begin
            if (led != 4 || reports != 3 || !dut.storage_fault || dut.fram_clean ||
                erase_reads != 1092) $fatal(1,"final erase response");
        end else if (led != 2 || reports != 3 || !rebooted || restores != 2 ||
                     reads != 819 || writes != 273 || root_words != 8)
            $fatal(1,"reports %d restores %d reads %d writes %d root %d",reports,restores,reads,writes,root_words);
        if (!$test$plusargs("write_denied")) begin
            wait (erase_reads == 1092);
            for (int i=0;i<8736;i++) if (mem[i] !== 0) $fatal(1,"residue %d",i);
        end
        repeat (4200) @(posedge clk);
        if (dut.fram_clean !== (led == 2)) $fatal(1,"erase acknowledgement");
        if (dut.grant || dut.soc.u_bus.session_valid || dut.soc.u_bus.u_kem.slots.occupied ||
            dut.soc.u_bus.u_kem.slots.root_key !== 0) $fatal(1,"failed revocation");
        $display("PASS ULX3S Crypto F-RAM reports=%d reads=%d writes=%d cycles=%d",
                 reports,reads,writes,dut.elapsed);
        $finish;
    end
endmodule
`default_nettype wire
