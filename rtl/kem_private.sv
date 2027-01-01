// CPU command aperture and private ML-KEM key path. No MMIO seed, mask,
// decapsulation key or shared-secret register. Slot zero is reserved.
`default_nettype none
`timescale 1ns/1ps
module kem_private #(
    parameter logic [7:0] GenerateMask = 8'hfe,
    parameter bit OmitSlotZero = 0
) (
    input wire clk, rst_n,
`ifdef QUARC_CRYPTO_RETAIN
`ifdef QUARC_CRYPTO_FRAM
    output wire fram_cs_n, fram_sck, fram_mosi,
    input wire fram_miso,
`endif
    output wire storage_fault,
    input wire cold_n, wipe_all, retain_grant, restore_allowed,
    output wire wipe_done, restoring,
`endif
    input wire command_allowed,
    output wire idle, slot_valid, commit,
    input wire bus_req, bus_we,
    input wire [3:0] bus_be,
    input wire [7:0] bus_addr,
    input wire [31:0] bus_wdata,
    output wire [31:0] bus_rdata,
    output wire bus_ack, irq_done, irq_error,
    input wire entropy_valid, entropy_fail,
    input wire [31:0] entropy_word,
    output wire entropy_ready,
    output logic session_valid,
    output wire [255:0] session0, session1
);
    wire start, keygen, encaps, wipe, done, clean, abort_op;
    wire engine_rst_n;
    wire pair_valid, pair_ready, key_valid, key_ready;
    wire [31:0] pair0, pair1, key0, key1, status, pk_data;
    wire [255:0] result0, result1;
    logic [8:0] ct_count, pk_pos, pk_count, ct_pos;
    logic pk_valid, ct_valid;
    wire [31:0] ct_result;
    logic [31:0] response;
    wire full_write = bus_req && bus_we && bus_be == 15 && idle;
    wire ct_we = full_write && bus_addr == 8'h20 && ct_count < 272;
    wire pk_we = full_write && bus_addr == 8'h30 && pk_count < 296;
    wire pk_re = bus_req && !bus_we && bus_addr == 8'h24 && idle && pk_valid && pk_pos < 296;
    wire ct_re = bus_req && !bus_we && bus_addr == 8'h34 && idle && ct_valid && ct_pos < 272;
    wire pk_full = pk_count == 296;
    wire ct_full = ct_count == 272;
    wire [2:0] slot = bus_wdata[6:4];
    wire engine_ready = command_allowed && !entropy_fail && (bus_wdata[3:0] == 2 ||
                         (bus_wdata[3:0] == 1 && ct_full) ||
                         (bus_wdata[3:0] == 5 && pk_full));
`ifdef QUARC_SE_SKY130
    // SRAM responses already carry the registered MMIO read authorization.
    assign bus_rdata = status | response | pk_data | ct_result;
`else
    assign bus_rdata = status | response;
`endif
    logic session_live;
`ifdef QUARC_CRYPTO_RETAIN
    assign session_valid = rst_n && !entropy_fail && retain_grant && !wipe_all && engine_rst_n && session_live;
`else
    assign session_valid = rst_n && !entropy_fail && session_live;
`endif
    assign session0 = session_valid ? result0 : 0;
    assign session1 = session_valid ? result1 : 0;

    always_ff @(posedge clk) begin
        response <= 0;
        if (!rst_n) begin
            ct_count <= 0;
            pk_pos <= 0;
            pk_count <= 0;
            ct_pos <= 0;
            ct_valid <= 0;
            pk_valid <= 0;
            session_live <= 0;
        end else begin
            if (start) begin
                ct_count <= 0;
                pk_pos <= 0;
                pk_count <= 0;
                ct_pos <= 0;
                ct_valid <= 0;
                pk_valid <= 0;
                session_live <= 0;
            end
            if (commit) begin
                ct_valid <= encaps;
                pk_valid <= keygen;
                session_live <= !keygen;
            end
`ifdef QUARC_CRYPTO_RETAIN
            if (!engine_rst_n || !retain_grant || wipe_all) session_live <= 0;
`endif
            if (entropy_fail) session_live <= 0;
            if (ct_we) begin
                ct_count <= ct_count + 1'b1;
                ct_valid <= 0;
            end
            if (pk_we) begin
                pk_count <= pk_count + 1'b1;
                pk_valid <= 0;
            end
            if (full_write && bus_addr == 8'h28) begin
                pk_pos <= 0;
                ct_count <= 0;
                pk_count <= 0;
                ct_pos <= 0;
            end
            if (ct_re) begin
`ifndef QUARC_SE_SKY130
                response <= ct_result;
`endif
                ct_pos <= ct_pos + 1'b1;
            end
            if (pk_re) begin
`ifndef QUARC_SE_SKY130
                response <= pk_data;
`endif
                pk_pos <= pk_pos + 1'b1;
            end
            if (bus_req && !bus_we && bus_addr == 8'h2c)
                response <= {26'b0,ct_valid,pk_full,entropy_fail,session_valid,pk_valid,ct_full};
        end
    end

`ifdef QUARC_CRYPTO_RETAIN
    // Fixed single-owner lab profile. The host cannot select the owner,
    // supply a restore command or program the epoch.
    wire ready, saved, usable, finished, failed;
`ifdef QUARC_CRYPTO_FRAM
    wire engine_entropy_ready, engine_entropy_valid, initializing;
`else
    wire [31:0] epoch;
    wire initializing = 0;
`endif
    logic recovering, generated, encapsulated, completed, denied;
    logic ack_q;
    logic [31:0] status_q;
    wire recover = retain_grant && restore_allowed && saved && !usable;
    assign restoring = initializing || recovering || recover;
    // Wait for the registered completion status before firmware can poll idle.
    assign idle = ready && !restoring && !finished && !failed;
    assign slot_valid = usable;
    wire submit = full_write && bus_addr == 0;
    wire gen = bus_wdata == 32'h12;
    wire enc = bus_wdata == 32'h05;
    wire issue = submit && engine_ready && retain_grant &&
                 ((gen && !saved) || enc || (bus_wdata == 32'h11 && usable));
    wire [2:0] operation = recover ? 0 : gen ? 1 : enc ? 4 : 3;
    wire generating;
    assign keygen = generating || (finished && generated);
    assign encaps = encapsulated;
    assign commit = finished && !recovering && retain_grant && !wipe_all && rst_n;
    assign bus_ack = ack_q;
    assign status = status_q;
    assign irq_done = 0;
    assign irq_error = 0;
    always_ff @(posedge clk) begin
        ack_q <= rst_n && bus_req;
        status_q <= 0;
        if (rst_n && bus_req && !bus_we && bus_addr == 4)
            status_q <= {27'b0,!idle,1'b0,denied,completed,idle};
        if (!rst_n || wipe_all || !retain_grant) begin
            recovering <= 0;
            generated <= 0;
            encapsulated <= 0;
            completed <= 0;
            denied <= 0;
        end else if (recover) recovering <= 1;
        else if (recovering) begin
            if (finished || failed) recovering <= 0;
        end else if (submit) begin
            generated <= issue && gen;
            encapsulated <= issue && enc;
            completed <= 0;
            denied <= !issue;
        end else if (finished || failed) begin
            completed <= finished;
            denied <= failed;
        end
    end
`ifdef QUARC_CRYPTO_FRAM
    quarc_fram_kue slots (
        .clk, .cold_n, .rst_n, .wipe_all, .retain_grant, .wipe_done,
        .ready, .saved, .usable, .finished, .failed, .request(recover || issue),
        .ct_full, .operation, .engine_rst_n, .start, .generating, .wipe,
        .done, .clean, .abort_op, .pair_valid, .key_ready, .pair0, .pair1,
        .pair_ready, .key_valid, .key0, .key1,
        .entropy_valid, .entropy_fail, .entropy_word, .entropy_ready, .initializing,
        .engine_ready(engine_entropy_ready), .engine_valid(engine_entropy_valid),
        .fram_cs_n, .fram_sck, .fram_mosi, .fram_miso, .storage_fault
    );
`else
    quarc_retained_kue slots (
        .clk_i(clk), .cold_ni(cold_n), .rst_ni(rst_n || wipe_all),
        .wipe_i(wipe_all), .wipe_done_o(wipe_done), .storage_fault,
        .req_i(recover || issue), .grant_i(retain_grant), .abort_i(1'b0),
        .op_i(operation), .owner_i(32'd1), .epoch_i(epoch), .epoch_o(epoch),
        .ready_o(ready), .retained_o(saved), .usable_o(usable),
        .done_o(finished), .error_o(failed),
        .start_o(start), .keygen_o(generating), .wipe_req_o(wipe), .engine_rst_no(engine_rst_n),
        .engine_done_i(done), .engine_clean_i(clean), .engine_abort_i(abort_op),
        .pair_valid_i(pair_valid), .pair_ready_o(pair_ready), .pair0_i(pair0), .pair1_i(pair1),
        .key_valid_o(key_valid), .key_ready_i(key_ready), .key0_o(key0), .key1_o(key1)
    );
`endif
`else
    assign engine_rst_n = rst_n;
    kue #(.OmitSlotZero(OmitSlotZero)) slots (
        .clk(clk), .rst_n(rst_n), .bus_req(bus_req), .bus_we(bus_we), .bus_be(bus_be),
        .bus_addr(bus_addr), .bus_wdata(bus_wdata), .bus_rdata(status), .bus_ack(bus_ack),
        .irq_done(irq_done), .irq_error(irq_error), .idle(idle), .commit(commit), .slot_valid(slot_valid),
        .provision_ok(GenerateMask[slot]), .erase_ok(1'b0), .grant_slot(slot),
        .policy(4'he), .use_limit(16'b0),
        .engine_ready(engine_ready), .engine_start(start), .engine_keygen(keygen), .engine_encaps(encaps),
        .engine_done(done), .engine_abort(abort_op), .engine_clean(clean), .wipe_req(wipe),
        .pair_valid(pair_valid), .pair_ready(pair_ready), .in0(pair0), .in1(pair1),
        .key_valid(key_valid), .key_ready(key_ready), .out0(key0), .out1(key1)
    );
`endif
    kem_engine engine (
        .clk(clk), .rst_n(engine_rst_n), .start(start), .keygen(keygen), .encaps(encaps), .wipe_req(wipe),
        .done(done), .clean(clean), .abort_op(abort_op),
`ifdef QUARC_CRYPTO_FRAM
        .entropy_valid(engine_entropy_valid), .entropy_fail, .entropy_word,
        .entropy_ready(engine_entropy_ready),
`else
        .entropy_valid(entropy_valid), .entropy_fail(entropy_fail),
        .entropy_word(entropy_word), .entropy_ready(entropy_ready),
`endif
        .pair_valid(pair_valid), .pair_ready(pair_ready), .pair0(pair0), .pair1(pair1),
        .key_valid(key_valid), .key_ready(key_ready), .key0(key0), .key1(key1),
`ifdef QUARC_SE_SKY130
        .ct_re(ct_re), .pk_re(pk_re),
`endif
        .ct_we(ct_we), .ct_addr(ct_count), .ct_data(bus_wdata), .pk_addr(pk_pos),
        .pk_we(pk_we), .pk_write_addr(pk_count), .ct_read_addr(ct_pos), .ct_result(ct_result),
        .pk_data(pk_data), .session0(result0), .session1(result1)
    );
endmodule
`default_nettype wire
