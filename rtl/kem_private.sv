// CPU command aperture and private ML-KEM key path. No MMIO seed, mask,
// decapsulation key or shared-secret register. Slot zero is reserved.
`default_nettype none
`timescale 1ns/1ps
module kem_private #(
    parameter logic [7:0] GenerateMask = 8'hfe,
    parameter bit OmitSlotZero = 0
) (
    input wire clk, rst_n,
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
            session_valid <= 0;
        end else begin
            if (start) begin
                ct_count <= 0;
                pk_pos <= 0;
                pk_count <= 0;
                ct_pos <= 0;
                ct_valid <= 0;
                pk_valid <= 0;
                session_valid <= 0;
            end
            if (commit) begin
                ct_valid <= encaps;
                pk_valid <= keygen;
                session_valid <= !keygen;
            end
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
    kem_engine engine (
        .clk(clk), .rst_n(rst_n), .start(start), .keygen(keygen), .encaps(encaps), .wipe_req(wipe),
        .done(done), .clean(clean), .abort_op(abort_op),
        .entropy_valid(entropy_valid), .entropy_fail(entropy_fail),
        .entropy_word(entropy_word), .entropy_ready(entropy_ready),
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
