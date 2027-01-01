// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_otp_kem;
    logic clk = 0, por_n = 0, rst_n = 0, access_i = 1, program_i = 1, factory_i = 1;
    logic [255:0] factory_key_i = 256'h000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f;
    logic otp_quiet_i = 1, otp_done_i = 0, otp_error_i = 0;
    logic [63:0] otp_data_i = 0;
    logic revoke_i = 0;
    wire wipe_i = 0;
    wire revoked_o, scrubbed_o;
    wire otp_start_o, otp_program_o, factory_done_o;
    wire [5:0] otp_slot_o;
    wire [63:0] otp_data_o;
    logic grant = 1, abort_op = 0, request = 0;
    logic [1:0] op = 0;
    logic rotate_i = 0;
    logic [31:0] owner = 17;
    logic [63:0] expected_epoch = 0;
    wire ready, usable, done, error, storage_fault, full, occupied;
    wire [63:0] epoch;
    logic [8:0] pk_addr = 0;
    logic entropy_valid = 1, entropy_fail = 0, ct_valid = 0;
    logic [31:0] entropy_word = 370, ct_data = 0;
    wire pk_valid, entropy_ready, ct_ready, session_valid;
    wire [31:0] pk_data;
    wire [255:0] session0, session1;
    wire cs_n, sck, mosi;
    logic miso = 0;
    logic [31:0] vector [0:871];
    integer cycles = 0;
    quarc_otp_kem dut (.*);
    always #5 clk = !clk;
    `include "tb/key_otp_model.svh"
    logic [7:0] mem[0:8735], opcode, shift;
    logic [15:0] base;
    logic wel = 0;
    integer bits = 0, writes = 0, reads = 0;
    always @(negedge cs_n) begin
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
            if (!((base >= 16'h2000 && base <= 16'h3100) ||
                  (base >= 16'h4000 && base <= 16'h5100)) || base[3:0] != 0)
                $fatal(1,"F-RAM address");
        end
        if (bits > 24 && bits%8 == 0 && opcode == 2) begin
            if (!wel || base[14] == dut.bank || (burns != 10 && burns != 12 && burns != 13)) $fatal(1,"write without reservation");
            mem[(base[14] ? 4368 : 0)+int'(base[12:0])+(bits-32)/8] = shift;
        end
    end
    always @(negedge sck) if (!cs_n) begin
        miso = 0;
        if (opcode == 5 && bits == 14) miso = wel;
        if (opcode == 3 && bits >= 24 && bits < 152)
            miso = mem[(base[14] ? 4368 : 0)+int'(base[12:0])+(bits-24)/8][7-bits%8];
    end
    always @(posedge cs_n) if (bits != 0 && por_n) begin
        case (opcode)
            4,6: wel = opcode == 6;
            5: if (bits != 16) $fatal(1,"status");
            2: begin writes = writes+1; wel = 0; end
            3: reads = reads+1;
            default: $fatal(1,"SPI command");
        endcase
    end
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (cycles > 2600000 || (storage_fault && !otp_error_i)) $fatal(1,"timeout or storage fault %d",dut.anchor.phase);
        if (entropy_valid && entropy_ready) entropy_word <= entropy_word + 1;
        if (!dut.anchor_valid && (ready || usable || session_valid || dut.root_key !== 0))
            $fatal(1,"access during scan");
        if (!session_valid && {session0,session1} !== 0) $fatal(1,"session leak");
    end
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic boot;
        rst_n = 0;
        por_n = 0;
        repeat (3) tick();
        if (dut.anchor.root !== 0 || dut.root_key !== 0 || dut.anchor.issued != 0 ||
            dut.anchor.published != 0 || dut.kem.controller.populated)
            $fatal(1,"volatile state");
        por_n = 1;
        rst_n = 1;
        while (!ready) tick();
        if (usable || session_valid || pk_valid) $fatal(1,"restored before request");
        for (integer n=0;n<3808;n++)
            if ({dut.kem.controller.slots.bank0.mem[n],dut.kem.controller.slots.bank1.mem[n]} !== 0)
                $fatal(1,"slot residue");
    endtask
    task automatic boot_no_access;
        rst_n = 0; repeat (2) tick(); rst_n = 1;
        repeat (200) tick();
        if (ready || dut.anchor_valid) $fatal(1,"opened without access");
        access_i = 1;
        boot();
    endtask
    task automatic command(input logic [1:0] cmd, input logic deny);
        while (!ready) tick();
        op = cmd;
        request = 1;
        tick();
        request = 0;
        while (!error && !done) tick();
        if ({done,error} !== {!deny,deny}) $fatal(1,"unexpected result op %d",cmd);
        tick();
        while (!ready) tick();
    endtask
    initial begin
        $readmemh("kat/kem_private.mem",vector);
        repeat (3) tick();
        por_n = 1;
        rst_n = 1;
        while (!factory_done_o) tick();
        if (burns != 9 || ready || dut.root_key !== 0) $fatal(1,"factory");
        factory_key_i = 0;
        factory_i = 0;
        boot();
        command(1,0);
        if (!occupied || epoch != 1 || burns != 11 || writes != 273 || reads != 273)
            $fatal(1,"publication");
        expected_epoch = 1;
        for (integer i=0;i<296;i++) begin
            pk_addr = i[8:0];
            tick();
            if (!pk_valid || pk_data !== vector[i]) $fatal(1,"public key %d",i);
        end
        boot();
        if (!occupied || epoch != 1 || dut.saved_owner != 17) $fatal(1,"anchor scan");
        program_i = 0;
        command(2,1);
        owner = 18;
        command(0,1);
        owner = 17;
        mem[8735] = mem[8735] ^ 1;
        command(0,1);
        if (usable || dut.kem.controller.populated) $fatal(1,"corrupt tag");
        mem[8735] = mem[8735] ^ 1;
        command(0,0);
        if (!usable || reads != 819 || burns != 11) $fatal(1,"restore");
        for (integer i=0;i<272;i++) begin
            if (!ct_ready) $fatal(1,"upload");
            ct_valid = 1;
            ct_data = vector[296+i];
            tick();
        end
        ct_valid = 0;
        command(3,0);
        if (!session_valid) $fatal(1,"missing session");
        for (integer j=0;j<8;j++)
            if ((session0[j*32+:32]^session1[j*32+:32]) !== vector[568+j])
                $fatal(1,"session mismatch %d",j);
        // Loss of access and a processor reset each close every output at once.
        access_i = 0;
        #1;
        if ({ready,usable,session_valid,pk_valid,done} !== 0 || dut.root_key !== 0 || {session0,session1} !== 0)
            $fatal(1,"access isolation");
        boot_no_access();
        command(0,0);
        rst_n = 0;
        #1;
        if ({ready,usable,session_valid,pk_valid,done} !== 0) $fatal(1,"reset isolation");
        repeat (2) tick();
        if (dut.anchor.root !== 0) $fatal(1,"root survived processor reset");
        boot();
        command(0,0);
        reads = 819; // the totals below leave out these two restores
        // A persistent macro fault must not pin the volatile banks in reset.
        otp_error_i = 1;
        #1;
        if (!storage_fault || ready || session_valid || {session0,session1} !== 0 ||
            dut.root_key !== 0 || usable) $fatal(1,"storage fault isolation");
        repeat (4100) tick();
        for (integer n=0;n<3808;n++)
            if ({dut.kem.controller.slots.bank0.mem[n],dut.kem.controller.slots.bank1.mem[n]} !== 0)
                $fatal(1,"slot not scrubbed on fault");
        if (dut.anchor.root !== 0 || {dut.kem.result0,dut.kem.result1} !== 0)
            $fatal(1,"secret survived fault");
        otp_error_i = 0;
        boot();
        // Rotation requires an independent grant, the live owner and epoch.
        rotate_i = 1;
        command(1,1); // read-only
        program_i = 1;
        owner = 18; command(1,1); owner = 17;
        expected_epoch = 0; command(1,1); expected_epoch = 1;
        if (burns != 11 || writes != 273) $fatal(1,"denied rotation mutated storage");

        // Cut power after readback and before the publication burn.
        op = 1; request = 1; tick(); request = 0;
        while (!dut.commit_req && !error) tick();
        if (error || usable || pk_valid || burns != 12 || writes != 546 || reads != 1092)
            $fatal(1,"unpublished replacement");
        rotate_i = 0;
        boot();
        if (epoch != 1 || !dut.bank || dut.high_water != 2 || !occupied)
            $fatal(1,"abandoned ticket");
        command(0,0);
        if (!usable) $fatal(1,"old key lost");
        boot();
        rotate_i = 1;
        command(1,0);
        rotate_i = 0;
        if (epoch != 3 || dut.bank || !occupied || burns != 14 || writes != 819 ||
            reads != 1638 || usable || pk_valid) $fatal(1,"rotation publication");
        expected_epoch = 3;
        pk_addr = 0; tick();
        if (!usable || !pk_valid || pk_data === vector[0]) $fatal(1,"new key");
        boot();
        expected_epoch = 1; command(0,1);
        expected_epoch = 3; command(0,0);
        if (!usable || reads != 1911 || dut.saved_owner != 17) $fatal(1,"rotated restore");
        command(2,0);
        boot();
        expected_epoch = 4;
        command(0,1);
        if (occupied || epoch != 4 || burns != 16 || reads != 1911 || full)
            $fatal(1,"retirement replay");
        revoke_i = 1;
        while (!revoked_o) tick();
        revoke_i = 0;
        por_n = 0;
        repeat (3) tick();
        por_n = 1;
        program_i = 0;
        request = 1;
        repeat (4200) begin
            tick();
            if (ready || usable || session_valid || dut.root_key !== 0 ||
                (otp_start_o && otp_slot_o != 41)) $fatal(1,"revoked access");
        end
        if (!revoked_o || burns != 17 || reads != 1911) $fatal(1,"revocation lost");
        $display("PASS OTP and SPI F-RAM ML-KEM recovery, rotation, retirement and revocation in %d cycles",cycles);
        $finish;
    end
endmodule
`default_nettype wire
