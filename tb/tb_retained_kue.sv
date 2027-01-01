`timescale 1ns/1ps
`default_nettype none
module tb_retained_kue;
    logic clk_i = 0, cold_ni = 0, rst_ni = 0, wipe_i = 0;
    logic req_i = 0, grant_i = 1, abort_i = 0;
    logic [2:0] op_i = 0;
    logic [31:0] owner_i = 17, epoch_i = 0;
    wire [31:0] epoch_o, pair0_i, pair1_i, key0_o, key1_o;
    wire storage_fault, ready_o, retained_o, usable_o, wipe_done_o, done_o, error_o;
    wire engine_rst_no, start_o, keygen_o, wipe_req_o, engine_done_i, engine_clean_i, engine_abort_i;
    wire pair_valid_i, pair_ready_o, key_valid_o, key_ready_i;
    wire [255:0] session0, session1;
    wire entropy_ready;
    logic [31:0] entropy_word = 370;
    logic [31:0] vector [0:871];
    logic [8:0] addr = 0;
    logic write_ct = 0;
    wire [31:0] pk;
    quarc_retained_kue dut (.*);
    kem_engine engine (
        .clk(clk_i), .rst_n(engine_rst_no), .start(start_o), .keygen(keygen_o),
        .encaps(1'b0), .wipe_req(wipe_req_o), .done(engine_done_i),
        .clean(engine_clean_i), .abort_op(engine_abort_i),
        .entropy_valid(1'b1), .entropy_fail(1'b0), .entropy_word, .entropy_ready,
        .pair_ready(pair_ready_o), .pair_valid(pair_valid_i), .pair0(pair0_i), .pair1(pair1_i),
        .key_valid(key_valid_o), .key_ready(key_ready_i), .key0(key0_o), .key1(key1_o),
        .ct_we(write_ct), .ct_addr(addr), .ct_data(vector[296+addr]), .pk_addr(addr),
        .pk_data(pk), .pk_we(1'b0), .pk_write_addr(9'b0), .ct_read_addr(9'b0),
        .ct_result(), .session0, .session1
    );
    always #5 clk_i = !clk_i;
    integer cycles = 0;
    always @(posedge clk_i) begin
        cycles <= cycles + 1;
        if (cycles > 1000000) $fatal(1,"TIMEOUT op %d slot %d",op_i,dut.slots.state);
        if (entropy_ready) entropy_word <= entropy_word + 1;
        if (!key_valid_o && {key0_o,key1_o} !== 64'b0) $fatal(1,"key exposed");
        if (rst_ni && dut.restore && (usable_o || start_o || dut.populated))
            $fatal(1,"early restore");
    end
    task automatic tick;
        @(negedge clk_i);
    endtask
    task automatic idle;
        while (ready_o !== 1) tick();
    endtask
    task automatic request(input logic [2:0] op);
        idle();
        req_i = 1;
        op_i = op;
        tick();
        req_i = 0;
    endtask
    task automatic result(input logic deny);
        while (!done_o && !error_o) tick();
        if ({done_o,error_o} !== {!deny,deny}) $fatal(1,"op %d expected denial %d",op_i,deny);
        tick();
    endtask
    task automatic reset;
        rst_ni = 0;
        #1;
        if ({ready_o,start_o,pair_ready_o,key_valid_o,usable_o} !== 0) $fatal(1,"active in reset");
        tick();
        rst_ni = 1;
        tick();
        idle();
        if (usable_o || dut.populated || !retained_o) $fatal(1,"reset");
        check_empty();
    endtask
    task automatic check_empty;
        for (integer j=0;j<544;j++)
            if ({dut.slots.bank0.mem[j],dut.slots.bank1.mem[j]} !== 64'b0)
                $fatal(1,"partial load survived %d",j);
    endtask

    initial begin
        $readmemh("kat/kem_private.mem",vector);
        repeat (4) tick();
        cold_ni = 1;
        rst_ni = 1;
        tick();
        request(0); result(1);
        request(1); result(0);
        if (epoch_o !== 1) $fatal(1,"epoch");
        epoch_i = 1;
        idle();
        for (integer i=0;i<296;i++) begin
            addr = i[8:0];
            tick();
            if (pk !== vector[i]) $fatal(1,"public key %d",i);
        end
        reset();
        request(3); result(1);
        request(1); result(1);
        epoch_i = 0;
        request(0); result(1);
        epoch_i = 1;
        owner_i = 42;
        request(0); result(1);
        owner_i = 17;
        request(0); repeat (400) tick();
        reset();
        request(0); repeat (200) tick();
        grant_i = 0;
        tick();
        result(1);
        grant_i = 1;
        idle();
        check_empty();
        request(0);
        wait (dut.stored);
        @(negedge clk_i);
        abort_i = 1;
        tick();
        abort_i = 0;
        result(1);
        idle();
        check_empty();
        request(0); result(0);
        if (!usable_o) $fatal(1,"not restored");
        write_ct = 1;
        for (integer i=0;i<272;i++) begin
            addr = i[8:0];
            tick();
        end
        write_ct = 0;
        request(3); result(0);
        for (integer i=0;i<8;i++)
            if ((session0[i*32+:32]^session1[i*32+:32]) !== vector[568+i])
                $fatal(1,"restored session %d",i);
        grant_i = 0;
        tick();
        if ({session0,session1} !== 512'b0 || usable_o) $fatal(1,"session revocation");
        grant_i = 1;
        request(0); result(0);
        request(3);
        wait (key_valid_o);
        @(negedge clk_i);
        owner_i = 42;
        #1;
        if ({key_valid_o,key0_o,key1_o} !== 65'b0) $fatal(1,"owner changed");
        tick();
        result(1);
        idle();
        check_empty();
        request(2); result(1);
        owner_i = 17;
        request(0); result(0);
        request(2); result(0);
        idle();
        if (retained_o || usable_o || epoch_o !== 2) $fatal(1,"retire");
        check_empty();
        epoch_i = 2;
        request(1);
        wait (dut.staged);
        @(negedge clk_i);
        abort_i = 1;
        tick();
        abort_i = 0;
        result(1);
        idle();
        if (retained_o || usable_o || epoch_o !== 2) $fatal(1,"aborted generation");
        check_empty();
        request(1); result(0);
        epoch_i = 3;
        idle();
        wipe_i = 1;
        tick();
        while (wipe_done_o !== 1) tick();
        check_empty();
        if (storage_fault || dut.populated || epoch_o !== 4) $fatal(1,"wipe");
        for (integer i=0;i<1088;i++)
            if ({dut.retained.share0.mem[i],dut.retained.share1.mem[i]} !== 64'b0)
                $fatal(1,"retained copy %d",i);
        $display("PASS retained KUE ML-KEM recovery in %d cycles",cycles);
        $finish;
    end
endmodule
`default_nettype wire
