// SPDX-License-Identifier: CERN-OHL-P-2.0
// Destructive lab self-test. All keys and entropy are public test data.
// The policy banks and OTP emulation survive local reset only.
`timescale 1ns/1ps
`default_nettype none
module ulx3s_managed_kem (
    input wire clk_25mhz, fram_miso,
    output wire fram_cs_n, fram_sck, fram_mosi,
    output wire [2:0] led
);
    wire clk = clk_25mhz;
    typedef enum logic [4:0] {
        Init, Factory, Provision, WaitProv, Generate, WaitKey, Lock, WaitLock,
        Restart, Restore, WaitRestore, Fetch, Upload, Decap, WaitSession,
        Compare, Retire, WaitRma, RestartRma, Wipe, Confirm, Passed, Failed
    } phase_t;
    logic [4:0] phase = Init;
    logic [22:0] elapsed = 0;
    wire running = phase != Passed && phase != Failed;
    assign led = {phase == Failed,phase == Passed,running};
    wire por_n = phase != Init && phase != Restart && phase != RestartRma;
    wire transition = phase == Provision || phase == Lock || phase == Retire;
    wire [1:0] target = phase == Provision ? 1 : phase == Lock ? 2 : 3;
    wire factory = phase == Factory;
    wire isolated = factory || phase == Wipe || phase == Confirm;
    wire policy_ready, policy_fault, published, denied, advance, lc_fault, lc_err;
    wire wipe_req, wipe_done, factory_done, revoked, policy_error, storage_fault;
    wire [1:0] policy_state, lifecycle_state, bank_we, selector_data;
    wire [67:0] bank_data;
    wire selector_we;
    logic [67:0] bank0 = {~34'd1,34'd1}, bank1 = 0;
    logic [1:0] selector = 2'b10;
    logic sealed = 0;
    always_ff @(posedge clk) begin
        if (bank_we[0]) bank0 <= bank_data;
        if (bank_we[1]) bank1 <= bank_data;
        if (selector_we) selector <= selector_data;
        if (factory_done) sealed <= 1;
    end
    policy_store store (
        .clk, .rst_n(por_n), .advance, .target, .confirm(1'b0), .verified_version(0),
        .ready(policy_ready), .fault(policy_fault), .state(policy_state),
        .version_floor(), .done(published), .denied, .program_ack(1'b1),
        .bank0, .bank1, .selector, .bank_we, .selector_we, .selector_data, .bank_data
    );
    lifecycle #(.Managed(1),.ColdReset(1)) lc (
        .clk, .cold_n(por_n), .rst_n(por_n), .advance, .target, .transition,
        .authorized(policy_ready && policy_state == lifecycle_state), .clients_idle(1'b1),
        .restore(policy_ready), .restored_state(policy_state),
        .state(lifecycle_state), .fault(lc_fault), .root_valid(sealed),
        .slot_valid(1'b1), .wipe_done, .wipe_req, .transition_done(),
        .transition_err(lc_err), .bus_req(1'b0), .bus_we(1'b0), .bus_addr(8'b0),
        .bus_rdata(), .bus_ack(), .bus_err(), .command(8'b0), .allowed()
    );

    // Internal, configuration-initialized RAM. Reject a second write.
    logic [63:0] cells [0:63];
    initial for (integer n=0;n<64;n++) cells[n] = 0;
    wire start, program_word;
    wire [5:0] slot;
    wire [63:0] data;
    logic [63:0] sensed;
    logic reply = 0, otp_error = 0;
    always_ff @(posedge clk) begin
        reply <= start;
        sensed <= start && !program_word ? cells[slot] : 0;
        if (start && program_word) begin
            if (cells[slot] != 0 || slot > 41) otp_error <= 1;
            else cells[slot] <= data;
        end
    end

    wire ready, done, error, usable, occupied, entropy_ready, ct_ready, valid;
    wire [63:0] epoch;
    wire [255:0] session0, session1;
    logic [31:0] entropy = 370;
    logic [31:0] vector [0:871];
    initial $readmemh("kat/kem_private.mem",vector);
    logic [31:0] word_q;
    logic [9:0] index = 296;
    always_ff @(posedge clk) begin
        word_q <= vector[index];
        if (entropy_ready) entropy <= entropy + 1'b1;
    end
    wire request = ready && (phase == Generate || phase == Restore || phase == Decap);
    wire [1:0] op = phase == Generate ? 1 : phase == Decap ? 3 : 0;
    wire [63:0] expected_epoch = phase == Generate || phase == WaitKey ? 0 : 1;
    quarc_managed_kem kem (
        .clk, .por_n, .rst_n(por_n), .access_i(running), .program_i(1'b1),
        .factory_i(factory), .factory_key_i(256'h000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f),
        .policy_valid_i(policy_ready), .policy_fault_i(policy_fault), .lifecycle_fault_i(lc_fault),
        .policy_state_i(policy_state), .lifecycle_i(lifecycle_state), .isolated_i(isolated),
        .boot_confirmed_i(1'b1), .transition_i(transition), .wipe_req_i(wipe_req),
        .policy_error_o(policy_error), .wipe_done_o(wipe_done), .revoked_o(revoked),
        .factory_done_o(factory_done), .otp_start_o(start), .otp_program_o(program_word),
        .otp_slot_o(slot), .otp_data_o(data), .otp_quiet_i(!reply), .otp_done_i(reply),
        .otp_error_i(otp_error), .otp_data_i(sensed), .cs_n(fram_cs_n), .sck(fram_sck),
        .mosi(fram_mosi), .miso(fram_miso), .grant(running), .abort_op(1'b0),
        .request, .op, .rotate_i(1'b0), .owner(32'd17), .expected_epoch, .ready, .usable, .done, .error,
        .storage_fault, .full(), .occupied, .epoch, .entropy_valid(1'b1),
        .entropy_fail(1'b0), .entropy_word(entropy), .entropy_ready,
        .pk_addr(9'b0), .pk_valid(), .pk_data(), .ct_valid(phase == Upload),
        .ct_ready, .ct_data(word_q), .session_valid(valid), .session0, .session1
    );

    always_ff @(posedge clk) begin
        if (running) elapsed <= elapsed + 1'b1;
        if (running && (&elapsed || (por_n && (policy_error || storage_fault ||
            lc_err || denied || error || otp_error)))) phase <= Failed;
        else case (phase)
            Init: phase <= Factory;
            Factory: if (factory_done) phase <= Provision;
            Provision: phase <= WaitProv;
            WaitProv: if (published) phase <= Generate;
            Generate: if (ready) phase <= WaitKey;
            WaitKey: if (done) phase <= occupied && epoch == 1 ? Lock : Failed;
            Lock: phase <= WaitLock;
            WaitLock: if (published) phase <= Restart;
            Restart: phase <= Restore;
            Restore: if (ready) phase <= WaitRestore;
            WaitRestore: if (ready) phase <= usable ? Fetch : Failed;
            Fetch: phase <= Upload;
            Upload: if (ct_ready) begin
                index <= index + 1'b1;
                phase <= index == 567 ? Decap : Fetch;
            end
            Decap: if (ready) phase <= WaitSession;
            WaitSession: if (valid) phase <= Compare;
            Compare: begin
                if (!valid || (session0[index[2:0]*32+:32] ^ session1[index[2:0]*32+:32]) != word_q)
                    phase <= Failed;
                else if (index == 575) phase <= Retire;
                else begin index <= index + 1'b1; phase <= WaitSession; end
            end
            Retire: phase <= WaitRma;
            WaitRma: if (published) phase <= RestartRma;
            RestartRma: phase <= Wipe;
            Wipe: if (wipe_done) phase <= Confirm;
            Confirm: phase <= revoked && !wipe_req && !valid && !ready ? Passed : Failed;
            Passed, Failed: ;
            default: phase <= Failed;
        endcase
    end
endmodule
`default_nettype wire
