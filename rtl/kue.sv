// ML-KEM slot enforcer. See docs/key-slots.md for the private handshake.
// The bus has no key data register, address register or policy write port.
`default_nettype none
`timescale 1ns/1ps
module kue #(
    parameter integer Pairs = 544,
    parameter bit OmitSlotZero = 0
) (
    input  logic clk, rst_n,
    input  logic bus_req, bus_we,
    input  logic [3:0] bus_be,
    input  logic [7:0] bus_addr,
    input  logic [31:0] bus_wdata,
    output logic [31:0] bus_rdata,
    output logic bus_ack, irq_done, irq_error,
    output wire idle, commit, slot_valid,

    // Trusted provisioning controller, independent of CPU writes.
    input  logic provision_ok, erase_ok,
    input  logic [2:0] grant_slot,
    input  logic [3:0] policy,
    input  logic [15:0] use_limit,

    // Private engine interface. One accepted command at a time.
    input  logic engine_ready, engine_done, engine_abort, engine_clean,
    output logic engine_start, engine_keygen, engine_encaps, wipe_req,
    input  logic pair_valid,
    output logic pair_ready,
    input  logic [31:0] in0, in1,
    output logic key_valid,
    input  logic key_ready,
    output logic [31:0] out0, out1
);
    localparam integer Width = $clog2(Pairs);
    localparam logic [2:0] FirstSlot = OmitSlotZero ? 3'd1 : 3'd0;
    localparam integer Depth = (OmitSlotZero ? 7 : 8) * Pairs;
    localparam logic [3:0] Decap = 1, Keygen = 2, Erase = 4, Encaps = 5;
    typedef enum logic [3:0] {
        Boot, BootClean, Idle, Load, Fetch, Send, Finish, Clean, Scrub
    } state_t;
    state_t state;
    logic [7:0] valid;
    logic [3:0] flags [0:7];
    logic [15:0] count [0:7], lim [0:7];
    logic [2:0] slot;
    logic [Width-1:0] idx;
    logic done, denied, exhausted, failed;
    logic [1:0] irq_en;
    wire [2:0] target = bus_wdata[6:4];
    wire [3:0] op = bus_wdata[3:0];
    wire cmd = bus_req && bus_we && bus_addr == 0;
    wire full = bus_be == 4'hf && bus_wdata[31:7] == 0;
    wire allowed = valid[target] && flags[target][2:0] == 3'b110;
    wire limited = lim[target] != 0 && count[target] >= lim[target];
    wire last = idx == Width'(Pairs-1);
    wire active = state == Load || state == Fetch || state == Send || state == Finish;
    wire aborting = engine_abort || (engine_done && state != Finish);
    wire wiping = state == Boot || state == Scrub;
    // The public encapsulation selector remains zero even without a private slot.
    wire present = !OmitSlotZero || slot != 0;
    wire reserved = OmitSlotZero && target == 0;
    wire [2:0] physical = present ? slot - FirstSlot : 3'd0;
    wire read_en = rst_n && present && !aborting &&
                   (state == Fetch || (state == Send && !key_ready));
    wire write_en = rst_n && present && (wiping || (pair_ready && pair_valid));
    wire [$clog2(Depth)-1:0] addr = $clog2(Depth)'(physical * Pairs + idx);
    wire [31:0] q0, q1;
    keystore #(.Depth(Depth)) bank0 (
        .clk(clk), .read_en(read_en), .write_en(write_en), .addr(addr),
        .wdata(wiping ? 32'b0 : in0), .rdata(q0));
    keystore #(.Depth(Depth)) bank1 (
        .clk(clk), .read_en(read_en), .write_en(write_en), .addr(addr),
        .wdata(wiping ? 32'b0 : in1), .rdata(q1));

    assign pair_ready = rst_n && state == Load && !aborting;
    assign key_valid = rst_n && state == Send && !aborting;
    assign out0 = key_valid ? q0 : 0;
    assign out1 = key_valid ? q1 : 0;
    assign wipe_req = !rst_n || state == Clean || state == Boot || state == BootClean;
    assign slot_valid = |valid;
    assign idle = state == Idle;
    assign commit = rst_n && state == Clean && engine_clean && !failed && !engine_abort;
    assign irq_done = irq_en[0] && done;
    assign irq_error = irq_en[1] && (denied || exhausted);

    // Sticky status until the next command accepted in Idle.
    always_ff @(posedge clk) begin
        bus_ack <= rst_n && bus_req;
        bus_rdata <= 0;
        if (rst_n && bus_req && !bus_we) begin
            case (bus_addr)
                8'h04: bus_rdata <= {27'b0, state != Idle, exhausted, denied, done, state == Idle};
                8'h14: if (valid[slot]) bus_rdata <= {lim[slot], 12'b0, flags[slot]};
                8'h18: if (valid[slot]) bus_rdata <= {16'b0, count[slot]};
                default: bus_rdata <= 0;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        engine_start <= 0;
        if (!rst_n) begin
            state <= Boot;
            slot <= FirstSlot;
            idx <= 0;
            valid <= 0;
            irq_en <= 0;
            engine_keygen <= 0;
            engine_encaps <= 0;
            failed <= 0;
            done <= 0;
            denied <= 0;
            exhausted <= 0;
        end else if (active && aborting) begin
            failed <= 1;
            idx <= 0;
            state <= Clean;
        end else case (state)
            Boot, Scrub: begin
                if (!last) idx <= idx + 1'b1;
                else begin
                    idx <= 0;
                    flags[slot] <= 0;
                    count[slot] <= 0;
                    lim[slot] <= 0;
                    if (state == Boot) begin
                        slot <= slot + 1'b1;
                        if (slot == 7) state <= BootClean;
                    end else begin
                        done <= !failed;
                        denied <= failed;
                        state <= Idle;
                    end
                end
            end
            BootClean: if (engine_clean) state <= Idle;
            Idle: begin
                if (bus_req && bus_we && bus_addr == 8'h1c && bus_be == 4'hf)
                    irq_en <= bus_wdata[1:0];
                if (cmd) begin
                    done <= 0;
                    denied <= 0;
                    exhausted <= 0;
                    failed <= 0;
                    idx <= 0;
                    if (!full) denied <= 1;
                    else begin
                        slot <= target;
                        case (op)
                            Keygen: begin
                                if (reserved || !provision_ok || target != grant_slot || policy[2:0] != 3'b110 ||
                                    (valid[target] && flags[target][3]) ||
                                    !engine_ready || engine_abort || engine_done) denied <= 1;
                                else begin
                                    valid[target] <= 0;
                                    flags[target] <= policy;
                                    lim[target] <= use_limit;
                                    count[target] <= 0;
                                    engine_start <= 1;
                                    engine_encaps <= 0;
                                    engine_keygen <= 1;
                                    state <= Load;
                                end
                            end
                            Decap: begin
                                if (reserved || !allowed || !engine_ready || engine_abort || engine_done)
                                    denied <= 1;
                                else if (limited) exhausted <= 1;
                                else begin
                                    // Charge the use before the key moves. An abort
                                    // must not buy another observation of the key.
                                    if (count[target] != 16'hffff) count[target] <= count[target] + 1'b1;
                                    engine_start <= 1;
                                    engine_encaps <= 0;
                                    engine_keygen <= 0;
                                    state <= Fetch;
                                end
                            end
                            // Encapsulation takes a public key and never opens a slot.
                            Encaps: begin
                                if (target != 0 || !engine_ready || engine_abort || engine_done)
                                    denied <= 1;
                                else begin
                                    engine_start <= 1;
                                    engine_keygen <= 0;
                                    engine_encaps <= 1;
                                    state <= Finish;
                                end
                            end
                            Erase: begin
                                if (reserved || !erase_ok || target != grant_slot) denied <= 1;
                                else begin
                                    valid[target] <= 0;
                                    state <= Scrub;
                                end
                            end
                            default: denied <= 1;
                        endcase
                    end
                end
            end
            Load: if (pair_valid) begin
                if (last) state <= Finish;
                else idx <= idx + 1'b1;
            end
            Fetch: state <= Send;
            Send: if (key_ready) begin
                if (last) state <= Finish;
                else begin
                    idx <= idx + 1'b1;
                    state <= Fetch;
                end
            end
            Finish: if (engine_done) state <= Clean;
            Clean: begin
                if (engine_abort) failed <= 1;
                if (engine_clean) begin
                    if (failed || engine_abort) begin
                        if (engine_keygen) state <= Scrub;
                        else begin
                            denied <= 1;
                            state <= Idle;
                        end
                    end else begin
                        if (engine_keygen) valid[slot] <= 1;
                        done <= 1;
                        state <= Idle;
                    end
                    idx <= 0;
                end
            end
            default: begin
                valid <= 0;
                slot <= FirstSlot;
                idx <= 0;
                state <= Boot;
            end
        endcase
    end
`ifdef KUE_SCRUB_PROOF
    `include "kue_scrub.svh"
`endif
`ifdef FORMAL
    // Universal slot witness. Key contents and all input handshakes are arbitrary.
    (* anyconst *) logic [2:0] watch;
    logic past_valid = 0;
    wire locked = valid[watch] && flags[watch][3];
    wire erase_watch = state == Idle && cmd && full && op == Erase &&
                       target == watch && erase_ok && grant_slot == watch;
    wire watch_write = write_en && slot == watch;
    wire watched_valid = valid[watch];
    wire [15:0] watched_count = count[watch];
    wire start_use = state == Idle && cmd && full && op == Decap && target == watch &&
                     !reserved && allowed && !limited && engine_ready && !engine_abort && !engine_done;
    wire commit_key = state == Clean && engine_clean && !failed && !engine_abort &&
                      engine_keygen && slot == watch;
    always @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!rst_n);
        if (past_valid) begin
            assert(state <= Scrub);
            assert(idx < Pairs);
            assert(addr < Depth);
            if (OmitSlotZero) begin
                assert(!valid[0]);
                if (wiping || ((active || state == Clean) && !engine_encaps))
                    assert(slot != 0);
            end
            if (state == Boot || state == BootClean) assert(valid == 0);
            if (state == Scrub || state == Load) assert(!valid[slot]);
            if (state == Load) assert(engine_keygen);
            if (state == Fetch || state == Send) assert(!engine_keygen);
            if (engine_encaps) begin
                assert(!engine_keygen && !read_en && !key_valid && !pair_ready);
                assert(state != Fetch && state != Send && state != Load);
            end
            if ((active || state == Clean) && !engine_encaps) begin
                assert(flags[slot][2:0] == 3'b110);
                assert(valid[slot] == !engine_keygen);
                if (!engine_keygen) assert(lim[slot] == 0 || count[slot] <= lim[slot]);
            end
            // An abort is remembered until the command has ended in a denial.
            if ($past(rst_n && (active || state == Clean) && engine_abort))
                assert(failed || denied);
            if ($past(rst_n && failed && state == Clean)) assert(failed && !(done && !$past(done)));
            if (locked) assert(!watch_write);
            if ($past(locked && rst_n && !erase_watch)) assert(locked);
            if (watched_valid && !$past(watched_valid))
                assert($past(rst_n && commit_key));
            if (watched_valid && $past(watched_valid)) begin
                if ($past(rst_n && start_use && watched_count != 16'hffff))
                    assert(watched_count == $past(watched_count) + 1'b1);
                else assert(watched_count == $past(watched_count));
            end
            if ($past(rst_n && wiping && !last)) begin
                assert(wiping && slot == $past(slot));
                assert(idx == $past(idx) + 1'b1);
            end
            if (wiping && rst_n) assert(write_en && !read_en);
            if (state == Finish && !engine_encaps) assert(last);
            if (engine_start) begin
                assert($past(rst_n && state == Idle && cmd && full && engine_ready));
                assert(slot == $past(target));
                if (engine_keygen) assert($past(op == Keygen && provision_ok && grant_slot == target));
                else if (engine_encaps) assert($past(op == Encaps && target == 0));
                else assert($past(op == Decap && allowed && !limited));
            end
            if (!key_valid) assert({out0,out1} == 0);
            if (read_en || key_valid) assert(valid[slot] && !engine_keygen && count[slot] != 0);
            if (write_en) assert(!valid[slot]);
            if (done) assert(state == Idle);
            if (done && !$past(done)) begin
                assert($past((state == Clean && engine_clean && !failed && !engine_abort) ||
                             (state == Scrub && last && !failed)));
            end
        end
    end
`endif
endmodule
`default_nettype wire
