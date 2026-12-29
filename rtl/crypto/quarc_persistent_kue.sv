// SPDX-License-Identifier: CERN-OHL-P-2.0
// Private ML-KEM-768 slot 1. The caller supplies live per-operation
// authorization and a watchdog abort. Only the media port is untrusted.
`timescale 1ns/1ps
`default_nettype none
module quarc_persistent_kue (
    input wire clk, rst_n, grant, abort_op, request, rotate_i,
    input wire [2:0] op, // 0 restore, 1 generate, 2 retire, 3 decapsulate, 4 encapsulate
    input wire [31:0] owner,
    input wire [63:0] expected_epoch,
    output wire ready, usable,
    output logic done, error,
    input wire entropy_fail, ct_full,
    output wire engine_run, engine_start, gen, engine_wipe,
    input wire engine_done, clean, failed,
    input wire pair_valid, key_ready,
    input wire [31:0] pair0, pair1,
    output wire pair_ready, key_valid,
    output wire [31:0] key0, key1,
    output wire pk_valid, session_valid,
    input wire root_valid, anchor_valid, occupied, bank,
    input wire [255:0] root_key,
    input wire [31:0] saved_owner,
    input wire [63:0] epoch, high_water,
    output wire reserve_req, commit_req, commit_bank, commit_occupied,
    output wire [63:0] ticket,
    output wire [31:0] commit_owner,
    input wire anchor_ack, anchor_error,
    output wire media_req, media_write, media_bank,
    output wire [8:0] media_index,
    output wire [127:0] media_wdata,
    input wire media_idle, media_done, media_error,
    input wire [127:0] media_rdata
);
    localparam logic [2:0] Restore = 0, Generate = 1, Retire = 2, Decap = 3, Encap = 4;
    typedef enum logic [2:0] {Idle, Loading, Generating, Publishing, Retiring, UsingKey, Encapsulating} phase_t;
    phase_t phase;
    logic [31:0] client;
    logic [63:0] handle, candidate;
    logic selected, loaded, public_live, session_live, rotating;
    wire kue_idle, populated, commit, start, wipe, load, send_key;
    wire record_ready, staged, stored, rejected, receiving, restoring;
    wire [63:0] restored;
    wire busy = phase != Idle;
    wire encap = phase == Encapsulating;
    assign gen = phase == Generating;
    wire restore = phase == Loading;
    wire decap = phase == UsingKey;
    wire retiring = phase == Retiring;
    wire trusted = grant && !abort_op && root_valid && anchor_valid &&
                   !anchor_error && !media_error && !entropy_fail && !failed;
    wire matches_anchor = occupied && saved_owner == client && epoch == handle &&
                          bank == selected && epoch <= high_water;
    wire bound = trusted && owner == client;
    wire publish_ok = epoch == candidate && high_water == candidate && bank != selected &&
                      occupied == !retiring && saved_owner == (retiring ? 0 : client);
    wire fault = busy && (!bound || expected_epoch != handle || rejected ||
                 (rotating && !rotate_i) ||
                 ((gen || restore || decap || encap) && kue_idle) ||
                 ((restore || decap) && !matches_anchor) ||
                 ((phase == Publishing || retiring) && stored && !publish_ok));
    wire revoked = (session_live && !bound) || loaded && (!bound || !matches_anchor);
    wire run = rst_n && !fault && !revoked;
    assign ready = run && !busy && kue_idle && record_ready;
    assign usable = ready && loaded && populated && expected_epoch == handle;
    // Separate generation and same-owner rotation. Neither may overwrite a
    // loaded volatile slot. The record engine always stages the inactive bank.
    wire permitted = trusted && (!rotate_i || op == Generate) && expected_epoch == epoch && high_water >= epoch &&
                     (!occupied || (saved_owner == owner && epoch != 0)) &&
                     ((op == Encap) || (op == Restore && occupied && !populated) ||
                      (op == Generate && occupied == rotate_i && !populated && !(&high_water)) ||
                      (op == Retire && occupied && !(&high_water)) ||
                      (op == Decap && usable && ct_full));
    wire accept = request && ready && permitted;
    // Retirement evicts the working copy even if durable retirement fails.
    assign engine_run = run && !(accept && op == Retire);
    assign pk_valid = usable && public_live;
    assign session_valid = ready && bound && session_live && expected_epoch == handle;
    assign engine_start = start && (gen || decap || encap) && engine_run;
    assign engine_wipe = wipe || restore;
    assign pair_ready = gen && receiving && load;
    assign key_valid = send_key && decap;

    always_ff @(posedge clk) begin
        done <= 0;
        error <= 0;
        if (!run) begin
            phase <= Idle;
            loaded <= 0;
            public_live <= 0;
            session_live <= 0;
            client <= 0;
            handle <= 0;
            selected <= 0;
            candidate <= 0;
            rotating <= 0;
            error <= rst_n && busy;
        end else begin
            if (reserve_req && anchor_ack) candidate <= ticket;
            case (phase)
                Idle: if (request && ready) begin
                    session_live <= 0;
                    if (!permitted) error <= 1;
                    else begin
                        rotating <= rotate_i;
                        client <= owner;
                        handle <= epoch;
                        selected <= bank;
                        public_live <= 0;
                        case (op)
                            Restore: phase <= Loading;
                            Generate: phase <= Generating;
                            Retire: begin loaded <= 0; phase <= Retiring; end
                            Decap: phase <= UsingKey;
                            Encap: phase <= Encapsulating;
                            default: phase <= Idle;
                        endcase
                    end
                end
                Generating: if (commit) phase <= Publishing;
                Publishing, Retiring: if (stored) begin
                    loaded <= !retiring;
                    public_live <= !retiring;
                    selected <= bank;
                    handle <= epoch;
                    done <= 1;
                    phase <= Idle;
                end
                Loading, UsingKey, Encapsulating: if (commit) begin
                    if (!encap) loaded <= 1;
                    session_live <= decap || encap;
                    done <= 1;
                    phase <= Idle;
                end
                default: begin phase <= Idle; loaded <= 0; error <= 1; end
            endcase
        end
    end

    // Both destinations accept the same generation pair on the same edge.
    // Wait for the verified tag write and engine cleanup before publishing.
    quarc_key_record record (
        .clk, .rst_n(run), .grant, .abort_op, .request(accept && op <= Retire),
        .op(op[1:0]), .owner, .expected_epoch, .ready(record_ready), .staged,
        .publish((gen && commit) || retiring), .done(stored), .error(rejected),
        .root_valid, .anchor_valid, .occupied, .bank, .root_key, .saved_owner,
        .epoch, .high_water, .reserve_req, .commit_req, .commit_bank, .commit_occupied,
        .ticket, .commit_owner, .anchor_ack, .anchor_error,
        .in_valid(gen && load && pair_valid), .in_ready(receiving), .in_pair({pair1,pair0}),
        .out_valid(restoring), .out_ready(restore && load), .out_pair(restored),
        .media_req, .media_write, .media_bank, .media_index, .media_wdata,
        .media_idle, .media_done, .media_error, .media_rdata
    );
    kue #(.OmitSlotZero(1)) slots (
        .clk, .rst_n(engine_run), .bus_req(accept && op != Retire),
        .bus_we(1'b1), .bus_be(4'hf), .bus_addr(8'b0),
        .bus_wdata(op == Encap ? 32'h05 : op == Decap ? 32'h11 : 32'h12),
        .bus_rdata(), .bus_ack(), .irq_done(), .irq_error(),
        .idle(kue_idle), .commit, .slot_valid(populated),
        .provision_ok(1'b1), .erase_ok(1'b0), .grant_slot(3'd1),
        .policy(4'he), .use_limit(16'b0), .engine_ready(1'b1),
        .engine_start(start), .engine_keygen(), .engine_encaps(),
        .engine_done(restore ? stored : engine_done),
        .engine_clean(clean && (!gen || staged)), .engine_abort(failed), .wipe_req(wipe),
        .pair_valid(restore ? restoring : (gen && receiving && pair_valid)),
        .pair_ready(load), .in0(restore ? restored[31:0] : pair0),
        .in1(restore ? restored[63:32] : pair1),
        .key_valid(send_key), .key_ready, .out0(key0), .out1(key1)
    );
endmodule
`default_nettype wire
