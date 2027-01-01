`timescale 1ns/1ps
`default_nettype none
module tb_kue;
`ifdef QUARC_SE_COMPACT
    localparam bit Compact = 1;
`else
    localparam bit Compact = 0;
`endif
    localparam integer Pairs = 544;
    logic clk = 0, rst_n = 0;
    always #20 clk = ~clk;
    logic bus_req = 0, bus_we = 0;
    logic [3:0] bus_be = 15;
    logic [7:0] bus_addr = 0;
    logic [31:0] bus_wdata = 0;
    wire [31:0] bus_rdata, out0, out1;
    wire idle, commit, slot_valid, bus_ack, irq_done, irq_error, engine_start, engine_keygen, engine_encaps, wipe_req;
    wire pair_ready, key_valid;
    logic provision_ok = 0, erase_ok = 0;
    logic [2:0] grant_slot = 0;
    logic [3:0] policy = 14;
    logic [15:0] use_limit = 1;
    logic engine_ready = 1, engine_done = 0, engine_abort = 0, engine_clean = 0;
    logic pair_valid = 0, key_ready = 0;
    logic [31:0] in0 = 0, in1 = 0;
    localparam integer First = Compact ? 1 : 0;
    kue #(.OmitSlotZero(Compact)) dut (.*);
    initial #8000000 $fatal(1,"TIMEOUT");
    always @(negedge clk) if (rst_n && !key_valid && {out0,out1} !== 0)
        $fatal(1,"FAIL: key visible while invalid");

    task tick;
        @(negedge clk);
`ifdef QUARC_SE_SKY130
        #4; // OpenRAM model settles three ns after the falling edge.
`endif
    endtask
    task access_bus(input logic wr, input [7:0] a, input [31:0] d);
        begin
            bus_req = 1; bus_we = wr; bus_addr = a; bus_wdata = d;
            tick();
            if (!bus_ack || bus_rdata !== (wr ? 0 : d))
                $fatal(1,"FAIL: reg %h got %h expected %h", a, bus_rdata, d);
            bus_req = 0;
        end
    endtask
    task command(input [31:0] c, input logic start_expected);
        begin
            access_bus(1,0,c);
            if (engine_start !== start_expected) $fatal(1,"FAIL: command %h", c);
        end
    endtask
    task reject_cmd(input [31:0] c);
        begin
            command(c,0);
            access_bus(0,4,5);
            if (!irq_error || irq_done) $fatal(1,"FAIL: policy irq");
        end
    endtask
`ifdef QUARC_SE_SKY130
    wire [63:0] pairs [0:7*Pairs-1];
    for (genvar n=0; n<7*Pairs; n++) begin : g_observe
        assign pairs[n] = {dut.bank0.storage.g_bank[n/512].ram.mem[n%512],
                           dut.bank1.storage.g_bank[n/512].ram.mem[n%512]};
    end
`endif
    task check_zero(input integer first, input integer n);
        integer i;
        for (i=first; i<first+n; i=i+1)
`ifdef QUARC_SE_SKY130
            if (pairs[i] !== 0)
`else
            if ({dut.bank0.mem[i],dut.bank1.mem[i]} !== 0)
`endif
                $fatal(1,"FAIL: stale pair %d",i);
    endtask
    task boot;
        begin
            rst_n = 0; tick(); rst_n = 1;
            repeat ((8-First)*Pairs) tick();
            check_zero(0,(8-First)*Pairs);
            access_bus(0,4,16);
            engine_clean = 1; tick(); engine_clean = 0;
            access_bus(0,4,1);
            access_bus(1,28,3);
        end
    endtask
    task complete_op;
        begin
            engine_done = 1; tick(); engine_done = 0;
            access_bus(0,4,16);
            if (!wipe_req || irq_done) $fatal(1,"FAIL: premature completion");
            engine_clean = 1; tick(); engine_clean = 0;
            access_bus(0,4,3);
            if (!irq_done || irq_error) $fatal(1,"FAIL: done irq");
        end
    endtask
    task generate_key(input integer s, input integer n);
        integer i;
        begin
            grant_slot = s[2:0];
            command(s*16+2,1);
            if (!engine_keygen) $fatal(1,"FAIL: wrong operation");
            command(4,0); // busy commands cannot retarget the stream
            for (i=0;i<n;i=i+1) begin
                in0 = 32'h12340000 + s*Pairs + i;
                in1 = 32'h87650000 + s*Pairs + i;
                pair_valid = 1;
                if (!pair_ready) $fatal(1,"FAIL: load stalled");
                tick();
                pair_valid = 0;
                if (i%37==0) tick();
            end
        end
    endtask
    task use_key(input integer s);
        integer i;
        begin
            command(s*16+1,1);
            if (engine_keygen) $fatal(1,"FAIL: wrong operation");
            for (i=0;i<Pairs;i=i+1) begin
                tick();
                if (i%13==0) begin
                    access_bus(0,4,16);
                    access_bus(0,8,0);
                end
                if (!key_valid || out0 !== 32'h12340000+s*Pairs+i ||
                    out1 !== 32'h87650000+s*Pairs+i) $fatal(1,"FAIL: pair %d",i);
                key_ready = 1; tick(); key_ready = 0;
            end
            complete_op();
        end
    endtask
    integer s;
    initial begin
        boot();
        reject_cmd(1); // empty
        reject_cmd(2); // no provisioning grant
        provision_ok = 1;
        reject_cmd(18); // grant covers slot 0 only
        policy = 13; reject_cmd(2); // signing policy
        policy = 2; reject_cmd(2); // missing NO_EXPORT
        policy = 14;
        reject_cmd(32'h82); // invalid slot
        bus_be = 1; reject_cmd(2); bus_be = 15;
        engine_ready = 0; reject_cmd(2); engine_ready = 1;
        for (s=First;s<8;s=s+1) begin
            generate_key(s,Pairs);
            complete_op();
            access_bus(0,20,32'h1000e);
        end
        grant_slot = 0;
        reject_cmd(0); reject_cmd(3); reject_cmd(4); reject_cmd(2);
        for (s=7;s>=First;s=s-1) begin
            use_key(s);
            access_bus(0,24,1);
            command(s*16+1,0); access_bus(0,4,9);
        end
        erase_ok = 1;
        if (Compact) begin
            reject_cmd(4); // even an explicit grant cannot erase slot zero
            reject_cmd(1);
            grant_slot = 1;
        end
        reject_cmd((First+1)*16+4);
        command(First*16+4,0);
        repeat (Pairs) tick();
        check_zero(0,Pairs);
        access_bus(0,4,3);
        reject_cmd(First*16+1);
        generate_key(First,Pairs-1);
        engine_done = 1; tick(); engine_done = 0; // short transfer
        engine_clean = 1; tick(); engine_clean = 0;
        repeat (Pairs) tick();
        check_zero(0,Pairs);
        access_bus(0,4,5);
        reject_cmd(First*16+1);
        use_limit = 0; policy = 6;
        generate_key(First,Pairs); complete_op();
        generate_key(First,Pairs); complete_op();
        command(First*16+1,1); tick();
        engine_abort = 1; tick(); engine_abort = 0;
        engine_clean = 1; tick(); engine_clean = 0;
        access_bus(0,4,5); access_bus(0,24,1); // an aborted use still counts
        use_key(First); use_key(First); access_bus(0,24,3);
        // A limited key cannot be read again after its last use aborts.
        use_limit = 1; generate_key(First,Pairs); complete_op();
        command(First*16+1,1); tick();
        engine_abort = 1; tick(); engine_abort = 0;
        engine_clean = 1; tick(); engine_clean = 0;
        access_bus(0,24,1); command(First*16+1,0); access_bus(0,4,9);
        use_limit = 0; generate_key(First,Pairs); complete_op();
        command(First*16+1,1); tick();
        boot();
        reject_cmd(First*16+1); reject_cmd(32'h71);
        $display("PASS: private slots, policy, transfers, cleanup and reset");
        $finish;
    end
endmodule
`default_nettype wire
