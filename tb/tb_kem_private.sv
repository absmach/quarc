`timescale 1ns/1ps
`default_nettype none
module tb_kem_private;
`ifdef QUARC_SE_SKY130
    localparam bit Compact = 1;
`elsif QUARC_SE_COMPACT
    localparam bit Compact = 1;
`else
    localparam bit Compact = 0;
`endif
    logic clk=0, rst_n=0;
    always #20 clk = !clk;
    logic bus_req=0, bus_we=0;
    logic [3:0] bus_be=15;
    logic [7:0] bus_addr=0;
    logic [31:0] bus_wdata=0;
    wire [31:0] bus_rdata;
    wire bus_ack, irq_done, irq_error, entropy_ready, session_valid;
    wire [255:0] session0, session1;
    // A[2,0] needs exactly three SHAKE128 blocks, A[2,2] needs a fourth.
    logic [31:0] entropy_word=370;
    logic entropy_valid=1, entropy_fail=0;
    logic command_allowed=1;
    wire idle, slot_valid;
    wire commit;
    localparam integer Slot2Base = Compact ? 544 : 1088;
    kem_private #(.OmitSlotZero(Compact)) dut (.*);
    integer cycles=0;
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (entropy_ready && entropy_valid) entropy_word <= entropy_word + 1;
        if (cycles > 2500000) $fatal(1,"TIMEOUT state %d hash %d",dut.engine.state,dut.engine.hash);
    end
    logic [31:0] expected [0:871];
    task write_reg(input [7:0] a, input [31:0] w);
        begin
            bus_req=1; bus_addr=a; bus_we=1; bus_wdata=w;
            @(negedge clk);
            bus_req=0;
        end
    endtask
    task read_reg(input [7:0] a);
        begin
            bus_req=1; bus_we=0; bus_addr=a;
            @(negedge clk);
`ifdef QUARC_SE_SKY130
            #4; // OpenRAM response settles after the falling edge.
`endif
            if (!bus_ack) $fatal(1,"FAIL: no ack");
            bus_req=0;
        end
    endtask
    task wait_status(input [31:0] value);
        begin
            read_reg(4);
            while (bus_rdata==16) read_reg(4);
            if (bus_rdata!==value) $fatal(1,"FAIL: status %h wanted %h",bus_rdata,value);
        end
    endtask
    task check_scrub;
        integer j;
        begin
`ifdef QUARC_SE_SKY130
            for (j=0; j<512; j=j+1)
                if (dut.engine.vector_lo.large_bank.ram.mem[j] !== 0) $fatal(1,"stale vector low");
            for (j=0; j<256; j=j+1)
                if ({dut.engine.vector_hi.small_bank.ram.mem[j],
                     dut.engine.accumulator.small_bank.ram.mem[j]} !== 0) $fatal(1,"stale scratch");
`else
            for (j=0; j<768; j=j+1)
                if (dut.engine.vec[j] !== 0) $fatal(1,"FAIL: stale vector");
            for (j=0; j<256; j=j+1)
                if (dut.engine.acc[j] !== 0) $fatal(1,"FAIL: stale accumulator");
`endif
            for (j=0; j<8; j=j+1)
                if ({dut.engine.d[j],dut.engine.z[j],dut.engine.message[j],dut.engine.sigma[j],
                     dut.engine.candidate[j],dut.engine.fallback[j]} !== 0)
                    $fatal(1,"FAIL: stale seed or intermediate");
        end
    endtask
    integer i, run, start_cycle, duration;
    initial begin
        $readmemh("kat/kem_private.mem",expected);
        repeat (4) @(negedge clk);
        rst_n=1;
        wait_status(1);
        write_reg(0,2); wait_status(5);
        start_cycle=cycles;
        write_reg(0,18); wait_status(3);
        check_scrub();
        $display("KeyGen command to completion in %0d cycles",cycles-start_cycle);
        for (i=0;i<296;i=i+1) begin
            read_reg(36);
            if (bus_rdata!==expected[i]) $fatal(1,"FAIL: pk[%d] %h != %h",i,bus_rdata,expected[i]);
        end
        read_reg(36);
        if (bus_rdata !== 0) $fatal(1,"public key read beyond end");
        write_reg(0,18); wait_status(5);
        write_reg(0,17); wait_status(5);
        for (run=0;run<3;run=run+1) begin
            for (i=0;i<272;i=i+1)
                write_reg(32,expected[296+i] ^ ((run==1 && i==0) ? 1 :
                                            (run==2 && i==271) ? 32'h01000000 : 0));
            start_cycle=cycles;
            write_reg(0,17); wait_status(3);
            check_scrub();
            if (run==0) duration=cycles-start_cycle;
            if (cycles-start_cycle!=duration) $fatal(1,"FAIL: variable decapsulation latency");
            if (!session_valid) $fatal(1,"FAIL: no session");
            for (i=0;i<8;i=i+1)
                if ((session0[i*32+:32]^session1[i*32+:32])!==expected[568+run*8+i])
                    $fatal(1,"FAIL: session %d word %d got %h expected %h",run,i,
                           session0[i*32+:32]^session1[i*32+:32],expected[568+run*8+i]);
            read_reg(24);
            if (bus_rdata!==run+1) $fatal(1,"FAIL: wrong count");
            $display("session %d verified in %d cycles",run,duration);
        end
        // One word short, with partial and unrelated writes that do not count.
        for (i=0;i<295;i=i+1) write_reg(48,expected[i]);
        bus_be=7; write_reg(48,expected[295]); bus_be=15;
        write_reg(0,5); wait_status(5);
        write_reg(40,0); // discard the short upload
        for (i=0;i<295;i=i+1) write_reg(48,expected[i]);
        write_reg(28,0);
        write_reg(0,5); wait_status(5);
        // The denied command leaves the last session alone.
        if (!session_valid || (session0[31:0]^session1[31:0]) !== expected[584])
            $fatal(1,"short public key changed the session");
        write_reg(40,0); // discard the short upload
        for (i=0;i<296;i=i+1) write_reg(48,expected[i]);
        start_cycle=cycles;
        write_reg(0,5); wait_status(3);
        $display("Encaps command to completion in %0d cycles",cycles-start_cycle);
        for (i=0;i<272;i=i+1) begin
            read_reg(52);
            if (bus_rdata!==expected[592+i]) $fatal(1,"FAIL: ciphertext[%d] %h != %h",i,bus_rdata,expected[592+i]);
        end
        read_reg(52);
        if (bus_rdata !== 0) $fatal(1,"ciphertext read beyond end");
        for (i=0;i<8;i=i+1)
            if ((session0[i*32+:32]^session1[i*32+:32])!==expected[864+i])
                $fatal(1,"FAIL: encapsulated session");
        for (i=0;i<296;i=i+1) write_reg(48,i==0 ? 32'hfff : expected[i]);
        write_reg(0,5); wait_status(5);
        if (session_valid || session0 !== 0 || session1 !== 0) $fatal(1,"FAIL: invalid key accepted");
        check_scrub();
        // Stall while seeding, then fail the source partway through keygen.
        // No partial result may escape and the reserved slot must stay empty.
        entropy_valid=0;
        write_reg(0,34);
        repeat (12) @(negedge clk);
        read_reg(4);
        if (bus_rdata!==16) $fatal(1,"FAIL: ignored entropy backpressure");
        write_reg(0,18);
        read_reg(36);
        if (bus_rdata!==0) $fatal(1,"FAIL: key read while busy");
        entropy_valid=1;
        repeat (24000) @(negedge clk);
        entropy_fail=1;
        wait_status(5);
        check_scrub();
        read_reg(20);
        if (bus_rdata!==0 || session_valid) $fatal(1,"FAIL: committed after source failure");
`ifdef QUARC_SE_SKY130
        // Slot 2 spans rows 32..511 of macro 1 and 0..63 of macro 2.
        for (i=32;i<512;i=i+1)
            if ({dut.slots.bank0.storage.g_bank[1].ram.mem[i],
                 dut.slots.bank1.storage.g_bank[1].ram.mem[i]} !== 0)
                $fatal(1,"FAIL: aborted slot head was not erased");
        for (i=0;i<64;i=i+1)
            if ({dut.slots.bank0.storage.g_bank[2].ram.mem[i],
                 dut.slots.bank1.storage.g_bank[2].ram.mem[i]} !== 0)
                $fatal(1,"FAIL: aborted slot tail was not erased");
`else
        for (i=0;i<544;i=i+1)
            if ({dut.slots.bank0.mem[Slot2Base+i],dut.slots.bank1.mem[Slot2Base+i]} !== 0)
                $fatal(1,"FAIL: aborted slot was not erased");
`endif
        $display("PASS: private ML-KEM keygen, encapsulation, decapsulation and implicit rejection");
        $finish;
    end
endmodule
`default_nettype wire
