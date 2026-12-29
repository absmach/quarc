// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_policy_fram;
    logic clk=0, cold=0, rst=1, abort_req=0;
    logic factory=1, grant=1, eligible=1, isolated=1, init_start=0;
    wire idle, done, error; wire [31:0] rd;
    logic [31:0] id=1, version=9;
    logic start=0, verdict=0, health=0, commit_req=0;
    wire init_ready, init_done, fault, req, wr, rom, app, debug_en;
    wire ready, verify, trial, healthy, confirmed, wipe;
    wire [31:0] wd, minimum;
    wire [2:0] addr;
    wire [1:0] lc;
    wire [3:0] failure;
    always #20 clk=!clk;
    quarc_rot_managed dut (
        .clk_i(clk), .cold_ni(cold), .rst_ni(rst), .abort_i(abort_req),
        .factory_i(factory), .factory_grant_i(grant), .eligible_i(eligible),
        .isolated_i(isolated), .init_start_i(init_start), .init_floor_i(32'd7),
        .init_ready_o(init_ready), .init_done_o(init_done), .fault_o(fault),
        .req_o(req), .write_o(wr), .addr_o(addr), .wdata_o(wd),
        .idle_i(idle), .done_i(done), .error_i(error), .rdata_i(rd),
        .trust_valid_i(1'b1), .pmp_locked_i(1'b1), .ram_locked_i(1'b1),
        .wipe_done_i(1'b0), .wipe_req_o(wipe), .debug_enable_o(debug_en),
        .rom_enable_o(rom), .app_enable_o(app), .start_ready_o(ready),
        .verify_ready_o(verify), .trial_o(trial), .healthy_o(healthy),
        .confirmed_o(confirmed), .start_i(start), .attempt_i(id),
        .source_i(2'd0), .image_i(256'd1), .verdict_valid_i(verdict),
        .signature_ok_i(1'b1), .key_allowed_i(1'b1), .verdict_attempt_i(id),
        .verdict_source_i(2'd0), .verdict_image_i(256'd1), .version_i(version),
        .health_valid_i(health), .health_ok_i(1'b1), .health_attempt_i(id),
        .commit_i(commit_req), .commit_attempt_i(id), .recovery_ok_i(1'b1),
        .recovery_version_i(version), .lifecycle_o(lc), .floor_o(minimum),
        .failure_o(failure)
    );

    always @(posedge clk) if (cold) begin
        if (debug_en !== 0 || ((factory || fault || req) && {app,rom} !== 0))
            $fatal(1,"execution isolation");
        if (!factory && (init_ready || init_done)) $fatal(1,"factory visibility");
    end

    logic por=0;
    wire cs_n,sck,mosi;
    logic miso=0;
`ifdef POLICY_COUNTER
    wire otp_start,otp_program,full;
`ifdef ROT_MAPPED
    localparam integer SlotBits=4;
`else
    localparam integer SlotBits=2;
`endif
    localparam integer Slots=1<<SlotBits;
    wire [SlotBits-1:0] slot;
    wire [63:0] payload;
    logic [63:0] otp[0:Slots-1], response;
    logic reply=0, otp_error=0, drop=0;
    integer burns=0;
`ifdef POLICY_OTP
    wire adapter_start, adapter_program, adapter_quiet, adapter_done, adapter_error;
    wire [SlotBits-1:0] adapter_slot;
    wire [63:0] adapter_data, adapter_result;
    quarc_policy_otp #(.SlotBits(SlotBits)) adapter (
        .clk_i(clk),.por_ni(por),.client_live_i(cold && rst && !abort_req),
        .access_i(1'b1),.program_i(1'b1),
        .start_i(adapter_start),.write_i(adapter_program),.slot_i(adapter_slot),
        .data_i(adapter_data),.quiet_o(adapter_quiet),.done_o(adapter_done),
        .error_o(adapter_error),.data_o(adapter_result),
        .macro_start_o(otp_start),.macro_write_o(otp_program),.macro_slot_o(slot),
        .macro_data_o(payload),.macro_quiet_i(!reply),.macro_done_i(reply),
        .macro_error_i(otp_error),.macro_data_i(response)
    );
`endif
`ifdef ROT_MAPPED
    quarc_policy_counter counter (
`else
    quarc_policy_counter #(.SlotBits(SlotBits)) counter (
`endif
        .clk_i(clk),.cold_ni(cold),.rst_ni(rst),.abort_i(abort_req),.por_ni(por),
        .access_i(1'b1),.program_i(1'b1),.req_i(req),.write_i(wr),
        .addr_i(addr),.wdata_i(wd),.idle_o(idle),.done_o(done),
        .error_o(error),.rdata_o(rd),.full_o(full),
`ifdef POLICY_OTP
        .otp_start_o(adapter_start),.otp_program_o(adapter_program),.otp_slot_o(adapter_slot),
        .otp_data_o(adapter_data),.otp_data_i(adapter_result),.otp_quiet_i(adapter_quiet),
        .otp_done_i(adapter_done),.otp_error_i(adapter_error),
`else
        .otp_start_o(otp_start),.otp_program_o(otp_program),.otp_slot_o(slot),
        .otp_data_o(payload),.otp_data_i(response),.otp_quiet_i(!reply),
        .otp_done_i(reply),.otp_error_i(otp_error),
`endif
        .cs_no(cs_n),.sck_o(sck),.mosi_o(mosi),.miso_i(miso)
    );
    always @(posedge clk) begin
        reply <= otp_start;
        if (otp_start) begin
            response <= otp[slot];
            if (otp_program) begin
                if (otp[slot]!==0 || slot==0 || payload[63:32]!==~payload[31:0] ||
                    payload[31:0]<=otp[slot-1][31:0]) $fatal(1,"OTP programming");
                if (!drop) begin
                    otp[slot] <= payload;
                    burns <= burns+1;
                end
            end
        end
    end
`else
    wire launch,prog,quiet,complete,media_fault;
    wire [2:0] index;
    wire [41:0] code,result;
    quarc_policy_media media (
        .clk_i(clk),.cold_ni(cold),.rst_ni(rst),.abort_i(abort_req),
        .access_i(1'b1),.program_i(1'b1),.req_i(req),.write_i(wr),
        .addr_i(addr),.wdata_i(wd),.idle_o(idle),.done_o(done),
        .error_o(error),.rdata_o(rd),.start_o(launch),.program_o(prog),
        .index_o(index),.code_o(code),.quiet_i(quiet),.complete_i(complete),
        .fault_i(media_fault),.code_i(result)
    );
    quarc_policy_fram fram (
        .clk_i(clk),.por_ni(por),.start_i(launch),.program_i(prog),
        .index_i(index),.code_i(code),.quiet_o(quiet),.complete_o(complete),
        .fault_o(media_fault),.code_o(result),.cs_no(cs_n),.sck_o(sck),
        .mosi_o(mosi),.miso_i(miso)
    );

`endif
`include "tb/policy_fram_device.svh"

    task automatic tick;
        @(negedge clk);
    endtask
    task automatic reboot;
        cold=0; por=0; repeat(2) tick();
        por=1; cold=1; tick();
    endtask
    task automatic boot(input integer floor);
        reboot();
        while (!ready && !fault && failure==0) tick();
        if (!ready || minimum!==floor || lc!==2) $fatal(1,"boot floor %d",floor);
    endtask
    task automatic update;
        start=1; tick(); start=0;
        if (!verify) $fatal(1,"verifier");
        verdict=1; tick(); verdict=0;
        if (!trial || !app) $fatal(1,"trial");
        health=1; tick(); health=0;
        if (!healthy) $fatal(1,"health");
        commit_req=1; tick(); commit_req=0;
    endtask
`ifdef POLICY_COUNTER
    task automatic blocked;
        while (!fault) begin
            if (app || rom || confirmed) $fatal(1,"execution before fault");
            tick();
        end
        repeat(3) tick();
        if (!fault || app || rom || otp_program) $fatal(1,"fault isolation");
    endtask
    task automatic commit_floor(input integer value);
        version=value; update();
        while (!confirmed && !fault) tick();
        if (!confirmed || minimum!==value) $fatal(1,"commit");
    endtask
    logic [7:0] snapshot[0:48], latest[0:48];
    initial begin
        factory=0;
        for (int i=0;i<49;i++) mem[i]='1;
        {mem[0],mem[1],mem[2],mem[3],mem[4],mem[5]}=48'hfc0800000007;
        {mem[8],mem[9],mem[10],mem[11],mem[12],mem[13]}=48'hffa9ffffffe2;
        {mem[16],mem[17],mem[18],mem[19],mem[20],mem[21]}=48'hff4a00000007;
        mem[48]=8'ha5;
        for (int i=0;i<49;i++) snapshot[i]=mem[i];
        for (int i=0;i<Slots;i++) otp[i]=0;
        reboot(); blocked(); // Missing factory root.
        otp[0]={~32'd7,32'd7};
`ifdef POLICY_OTP
        // Independent devices cut on each edge from the first request
        // through blank sense, burn, both readbacks and confirmation.
        begin : publication_sweep
            integer cuts;
            logic reached;
            reached=0;
            for (cuts=0; cuts<32 && !reached; cuts=cuts+1) begin
                boot(7); update();
                while (!adapter_program && !fault) tick();
                if (fault) $fatal(1,"publication never started");
                repeat(cuts) tick();
                if (fault || burns>1 || (confirmed && burns!=1))
                    $fatal(1,"publication ordering at cut %d",cuts);
                reached=confirmed;
                boot(burns==1 ? 9 : 7);
                cold=0; por=0; tick();
                otp[1]=0; burns=0;
                for (int i=0;i<49;i++) mem[i]=snapshot[i];
            end
            if (!reached) $fatal(1,"no confirmation");
            $display("PASS: %0d reset points across OTP publication",cuts);
        end
`endif
        boot(7);
        update();
        while (!otp_program) tick();
        boot(7); // Cut before the irreversible edge.
        if (burns!=0) $fatal(1,"early burn");
        drop=1; update(); blocked(); // False acknowledgement, failed re-sense.
        drop=0; boot(7);
        update();
        while (!otp_program) tick();
        tick(); // Durable, but the client never consumed the response.
        boot(9);
        if (burns!=1 || mem[48]!==8'ha5) $fatal(1,"lost acknowledgement");
        commit_floor(9);
        if (burns!=1) $fatal(1,"same version wear");
        boot(9); commit_floor(15);
        boot(15);
        for (int i=0;i<49;i++) begin
            latest[i]=mem[i];
            mem[i]=snapshot[i];
        end
        reboot(); blocked(); // Genuine old bank A and correct bank parity.
        for (int i=0;i<49;i++) mem[i]=latest[i];
        boot(15);
        otp_error=1; #1;
        if (rom || app || !fault) $fatal(1,"lost OTP integrity");
        tick(); otp_error=0;
        boot(15); commit_floor(19);
        boot(19);
        for (int i=4;i<Slots;i++) begin
            commit_floor(16+i);
            boot(16+i);
        end
        if (!full || burns!=Slots-1) $fatal(1,"capacity");
        version=16+Slots; update(); blocked();
        boot(15+Slots);
        otp[1]=0; reboot(); blocked(); // Independent damaged-device fixtures.
        otp[1]={~32'd7,32'd7}; reboot(); blocked();
        otp[1]={~32'd9,32'd9}; otp[3][44]=!otp[3][44]; reboot(); blocked();
        $display("PASS: OTP publication cuts, re-sense, replay, capacity and damaged logs");
        $finish;
    end
`else
    task automatic cut(input integer at_addr,input integer count);
        cold=0; tick();
        for (int i=24;i<48;i++) mem[i]='1;
        boot(7);
        update();
        while (cs_n || opcode!=2 || int'(base)!=at_addr || bits!=count) tick();
        boot(at_addr==48 && count==32 ? 9 : 7);
    endtask
    initial begin
        for (int i=0;i<49;i++) mem[i]='1;
        reboot();
        while (!init_ready && !fault) tick();
        init_start=1; tick(); init_start=0;
        while (!init_done && !fault) tick();
        if (!init_done || mem[48]!==8'ha5 || wel) $fatal(1,"factory");
        factory=0;
        reboot();
        while (failure==0 && !fault) tick();
        if (failure!==2 || app || rom) $fatal(1,"manufacturing");
        // Separate lifecycle authority supplies a Locked floor-7 image.
        cold=0; tick();
        {mem[0],mem[1],mem[2],mem[3],mem[4],mem[5]}=48'hfc0800000007;
        {mem[8],mem[9],mem[10],mem[11],mem[12],mem[13]}=48'hffa9ffffffe2;
        {mem[16],mem[17],mem[18],mem[19],mem[20],mem[21]}=48'hff4a00000007;
        for (int a=24;a<=40;a+=8)
            for (int b=24;b<=72;b+=8) cut(a,b);
        for (int b=24;b<=32;b++) cut(48,b);
        if (mem[48]!==8'h5a) $fatal(1,"selector B");
        version=8; start=1; tick(); start=0; verdict=1; tick(); verdict=0; tick();
        if (failure!==6 || app) $fatal(1,"rollback");
        boot(9);
        version=10; update();
        while (!confirmed && !fault) tick();
        if (!confirmed || minimum!==10 || mem[48]!==8'ha5) $fatal(1,"selector A");
        boot(10);
        version=11; deny=1; update();
        while (!fault) tick();
        if (!media_fault || wel) $fatal(1,"WEL");
        deny=0; boot(10);
        drop_write=1; update();
        while (!fault) tick();
        if (!media_fault || mem[48]!==8'ha5) $fatal(1,"readback");
        drop_write=0; boot(10);
        // A client reset leaves the memory engine running. Drain its reply.
        update();
        while (cs_n || opcode!=2 || base!=48 || bits!=28) tick();
        rst=0; tick(); rst=1;
        while (!ready && !fault && failure==0) tick();
        if (!ready || minimum!==11 || mem[48]!==8'h5a) $fatal(1,"warm drain");
        mem[48]=8'ha4; reboot();
        while (!fault) tick();
        if (app || rom || !media_fault) $fatal(1,"bad token");
        mem[48]=8'h5a; mem[24][7]=0; reboot();
        while (!fault) tick();
        if (app || rom || !media_fault) $fatal(1,"padding");
        $display("PASS: managed SPI F-RAM, 30 cut points, rollback, WEL, readback and integrity");
        $finish;
    end
`endif
    initial #20000000 $fatal(1,"timeout bits=%d opcode=%h failure=%d fault=%b",bits,opcode,failure,fault);
endmodule
`default_nettype wire
