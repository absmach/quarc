// Embedded RoT uses synchronous cold reset. FPGA configuration initializes standalone state.
// Only a trusted controller may drive the transition and wipe handshakes.
`default_nettype none
`timescale 1ns/1ps
module lifecycle #(parameter bit Managed = 0, parameter bit ColdReset = 0) (
    input wire cold_n,
    // Managed mode only adopts a verified storage record. Authorization
    // starts a write and does not by itself change the live policy.
    input wire restore,
    input wire [1:0] restored_state,
    output wire advance,
    input  logic clk, rst_n,
    input  logic bus_req, bus_we,
    input  logic [7:0] bus_addr,
    output logic [31:0] bus_rdata,
    output logic bus_ack, bus_err,
    input  logic [7:0] command,
    output logic allowed,
    input  logic transition, authorized, clients_idle, root_valid, slot_valid,
    input  logic [1:0] target,
    output logic transition_done, transition_err,
    input  logic wipe_done,
    output logic wipe_req, fault,
    output logic [1:0] state
);
    localparam logic [1:0] Mfg = 0, Prov = 1, Locked = 2, Rma = 3;
    // Keep the distance-four encoding through state machine synthesis.
    localparam logic [7:0] MfgCode = 8'h0f, ProvCode = 8'h33,
                           LockedCode = 8'h55, RmaCode = 8'haa;
    (* keep, fsm_encoding = "none" *) logic [7:0] code;
    logic invalid, legal;
    logic fault_latched;
    logic wiped, wipe_armed;

    if (!ColdReset) begin : gen_fpga_init
        initial begin
            code = MfgCode;
            fault_latched = 0;
            wiped = 0;
            wipe_armed = 0;
        end
    end

    always_comb begin
        invalid = 0;
        state = Rma;
        case (code)
            MfgCode:    state = Mfg;
            ProvCode:   state = Prov;
            LockedCode: state = Locked;
            RmaCode:    state = Rma;
            default:    invalid = 1;
        endcase
        fault = invalid || fault_latched;
        wipe_req = fault || (state == Rma && !wiped);
        legal = 0;
        case (state)
            Mfg:    legal = target == Prov && root_valid && slot_valid;
            Prov:   legal = target == Locked || target == Rma;
            Locked: legal = target == Rma;
            default: legal = 0;
        endcase

        // PRD 5.3. This is eligibility only. The dispatcher must also
        // authenticate the request and apply per-key permissions.
        allowed = 0;
        if (rst_n && !fault && !transition) begin
            case (command)
                8'h01, 8'h40: allowed = 1; // ping, status
                8'h02, 8'h22, 8'h80: allowed = state != Rma;
                8'h10, 8'h20, 8'h30, 8'h60: allowed = state == Mfg || state == Prov;
                8'h11, 8'h12, 8'h21: allowed = state == Prov || state == Locked;
                8'h50: allowed = state != Mfg;
                8'h70: allowed = state != Rma;
                default: allowed = 0;
            endcase
        end
    end

    wire accept = authorized && clients_idle && legal && !fault;
    assign advance = rst_n && transition && accept;
    always @(posedge clk) begin
        if (Managed && restore && !fault && restored_state > state) begin
            case (restored_state)
                Prov: code <= ProvCode;
                Locked: code <= LockedCode;
                Rma: code <= RmaCode;
                default: code <= code;
            endcase
        end
        if (invalid) fault_latched <= 1;
        transition_done <= 0;
        transition_err <= 0;
        bus_ack <= rst_n && bus_req;
        bus_err <= rst_n && bus_req && (bus_we || bus_addr != 0);
        bus_rdata <= 0;
        if (rst_n && bus_req && !bus_we && bus_addr == 0)
            bus_rdata <= {28'b0, fault, wipe_req, state};

        if (!rst_n) {wiped, wipe_armed} <= 0;
        else begin
            if (transition) begin
                transition_done <= accept;
                transition_err <= !accept;
                if (accept && !Managed) begin
                    case (target)
                        Prov:   code <= ProvCode;
                        Locked: code <= LockedCode;
                        Rma:    code <= RmaCode;
                        default: code <= code;
                    endcase
                end
            end
            // Require a fresh acknowledgement, even if done was high on entry.
            if (wipe_req && !fault) begin
                if (!wipe_done) wipe_armed <= 1;
                else if (wipe_armed) wiped <= 1;
            end
        end
        if (ColdReset && !cold_n) begin
            code <= MfgCode;
            fault_latched <= 0;
            {wiped, wipe_armed} <= 0;
        end
    end

`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk) begin
        past_valid <= 1;
        if (past_valid) begin
            assert(state >= $past(state));
            if (Managed && state != $past(state)) begin
                assert($past(restore) && state == $past(restored_state));
                if (state == Rma) assert(wipe_req);
            end else if (state != $past(state)) begin
                assert($past(rst_n && transition && authorized && clients_idle && !fault));
                assert(state == $past(target));
                if ($past(state) == Mfg)
                    assert(state == Prov && $past(root_valid && slot_valid));
                if (state == Rma) assert(wipe_req);
            end
            if ($past(state) == Rma) assert(state == Rma);
            if ($past(wipe_req && !wipe_done)) assert(wipe_req);
            if ($past(!rst_n) && state == Rma) assert(wipe_req);
            if ($past(bus_req && bus_we && rst_n)) assert(bus_ack && bus_err && bus_rdata == 0);
            assert(bus_ack == $past(rst_n && bus_req));
            if (!$past(rst_n && transition && accept)) assert(!transition_done);
            if (!$past(rst_n && transition)) assert(!transition_err);
            if (advance) begin
                assert(rst_n && transition && authorized && clients_idle && legal && !fault);
                if (state == Mfg) assert(root_valid && slot_valid);
            end
            assert(!(transition_done && transition_err));
        end
        if (state != Rma) assert(!wiped && !wipe_armed);
        if (!rst_n || fault || transition) assert(!allowed);
        if (state == Rma && allowed)
            assert(command == 8'h01 || command == 8'h40 || command == 8'h50);
        if (state == Locked && (command == 8'h10 || command == 8'h20 ||
                               command == 8'h30 || command == 8'h60)) assert(!allowed);
    end
`endif
endmodule
`default_nettype wire
