// SPDX-License-Identifier: CERN-OHL-P-2.0
// Private OTP partition for one QK01 slot. The OTP interface and root
// sideload must stay inside the trusted boundary. See docs/key-record.md.
`timescale 1ns/1ps
`default_nettype none
module quarc_key_anchor #(
    parameter integer TimeoutBits = 18
) (
    input wire clk, rst_n, access_i, program_i,
    input wire factory_i,
    input wire [255:0] factory_key_i,
    input wire revoke_i,
    output wire revoked_o, factory_done_o,
    output wire otp_start_o, otp_program_o,
    output wire [5:0] otp_slot_o,
    output wire [63:0] otp_data_o,
    input wire otp_quiet_i, otp_done_i, otp_error_i,
    input wire [63:0] otp_data_i,
    output wire anchor_valid, anchor_error, anchor_ack, full,
    output wire [255:0] root_key,
    output wire occupied, bank,
    output wire [31:0] saved_owner,
    output wire [63:0] epoch, high_water,
    input wire reserve_req, commit_req, commit_bank, commit_occupied,
    input wire [63:0] ticket,
    input wire [31:0] commit_owner
);
    localparam logic [31:0] Seal = 32'h514b3031;
    localparam logic [5:0] Last = 40;
    localparam logic [5:0] KillSlot = 41;
    localparam logic [31:0] Kill = 32'h52455631; // REV1
    typedef enum logic [3:0] {Drain, Scan, Sense, Factory, Burn, WaitBurn,
        Verify, Compare, Sealed, Idle, Ack, Revoked, Failed} phase_t;
    phase_t phase;
    logic [TimeoutBits-1:0] elapsed;
    logic [5:0] addr;
    logic [255:0] root;
    logic [31:0] value, owner_q;
    logic [4:0] issued, published;
    logic revoking, bank_q, factory, committing, reserved;
    wire live = rst_n && access_i;
    wire [31:0] word_in = otp_data_i[31:0];
    wire intact = otp_data_i[63:32] == ~word_in;
    wire blank = otp_data_i == 0;
    wire [4:0] index = addr[5:1] - (addr[0] ? 5'd3 : 5'd4);
    wire scanning = phase == Scan || phase == Sense;
    wire modifying = phase == Burn || phase == WaitBurn || phase == Verify ||
                     phase == Compare || phase == Ack;
    wire waiting = phase == Sense || phase == WaitBurn || phase == Compare;
    wire timeout = (&elapsed) && (scanning || phase == Drain || (modifying && phase != Ack));
    wire bad = otp_error_i || timeout || (otp_done_i && !waiting && phase != Drain);
    wire same_reserve = reserve_req && !commit_req && ticket == {32'b0,value};
    wire same_commit = commit_req && !reserve_req && ticket == {59'b0,issued} &&
                       commit_bank != bank_q && commit_owner == value &&
                       commit_occupied == (value != 0);
    wire authorized = program_i && !factory_i && revoke_i;
    wire held = revoking ? authorized : program_i && (factory ? factory_i :
                             (!factory_i && (committing ? same_commit : same_reserve)));
    wire launch = phase == Scan || ((phase == Burn || phase == Verify) && held);
    assign otp_start_o = live && (revoke_i == revoking) && !bad && otp_quiet_i && !otp_done_i && launch;
    assign otp_program_o = otp_start_o && phase == Burn;
    assign otp_slot_o = otp_start_o ? addr : 0;
    assign otp_data_o = otp_program_o ? {~value,value} : 0;
    assign anchor_error = live && (bad || phase == Failed);
    assign revoked_o = live && !bad && phase == Revoked;
    assign factory_done_o = live && !revoke_i && !bad && phase == Sealed;
    assign anchor_valid = live && !revoke_i && !revoking && !bad && !factory && !factory_i && (phase == Idle || modifying);
    assign anchor_ack = anchor_valid && phase == Ack && program_i;
    assign root_key = anchor_valid ? root : 0;
    assign full = anchor_valid && issued == 16;
    assign occupied = anchor_valid && owner_q != 0;
    assign saved_owner = anchor_valid ? owner_q : 0;
    assign epoch = anchor_valid ? {59'b0,published} : 0;
    assign high_water = anchor_valid ? {59'b0,issued} : 0;
    assign bank = anchor_valid && bank_q;

    always_ff @(posedge clk) begin
        // Preempt ordinary traffic, discard volatile state and drain any
        // outstanding transfer before inspecting the independent fuse.
        if (!live || bad || phase == Failed || (modifying && !held) ||
            (phase != Revoked && (revoke_i || revoking) && (!revoking || !authorized))) begin
            revoking <= 0;
            if (!live) phase <= Drain;
            else if (!bad && phase != Failed && !revoking && authorized) begin
                revoking <= 1;
                phase <= Drain;
            end else phase <= Failed;
            elapsed <= 0;
            addr <= 0;
            root <= 0;
            value <= 0;
            owner_q <= 0;
            issued <= 0;
            published <= 0;
            bank_q <= 0;
            factory <= 0;
            committing <= 0;
            reserved <= 0;
        end else begin
            if (phase == Drain || scanning || modifying) elapsed <= elapsed + 1'b1;
            else elapsed <= 0;
            if (otp_done_i && waiting) elapsed <= 0;
            case (phase)
                Drain: if (otp_quiet_i && !otp_done_i) begin
                    factory <= factory_i;
                    addr <= KillSlot;
                    phase <= Scan;
                end
                Scan: if (otp_start_o) phase <= Sense;
                Sense: if (otp_done_i) begin
                    addr <= addr + 1'b1;
                    if (addr != Last) phase <= Scan;
                    else if (factory) phase <= Factory;
                    else phase <= Idle;
                    // Check revocation before exposing even one root word.
                    if (addr == KillSlot) begin
                        addr <= 0;
                        if (!blank) begin
                            if (intact && word_in == Kill) phase <= Revoked;
                            else phase <= Failed;
                        end else if (revoking) begin
                            addr <= KillSlot;
                            value <= Kill;
                            phase <= Burn;
                        end
                    end else if (factory) begin
                        if (!blank || !factory_i || !program_i) phase <= Failed;
                    end else if (addr < 8) begin
                        if (!intact) phase <= Failed;
                        root <= {root[223:0],word_in};
                    end else if (addr == 8) begin
                        if (!intact || word_in != Seal || root == 0 || (&root)) phase <= Failed;
                    end else if (addr[0]) begin
                        // A missing reservation cannot be followed by a later one.
                        if (!blank) begin
                            if (!intact || word_in != {27'b0,index} || index != issued+1'b1)
                                phase <= Failed;
                            else issued <= index;
                        end
                    end else if (!blank) begin
                        if (!intact || issued != index ||
                            (owner_q != 0 && word_in != 0 && owner_q != word_in))
                            phase <= Failed;
                        else begin
                            owner_q <= word_in;
                            published <= index;
                            bank_q <= !bank_q;
                        end
                    end
                end
                Factory: begin
                    if (!factory_i || !program_i || factory_key_i == 0 || (&factory_key_i))
                        phase <= Failed;
                    else begin
                        root <= factory_key_i;
                        value <= factory_key_i[255:224];
                        addr <= 0;
                        phase <= Burn;
                    end
                end
                Idle: begin
                    if (factory_i) phase <= Failed;
                    else if (reserve_req || commit_req) begin
                        if (!program_i || reserve_req == commit_req) phase <= Failed;
                        else if (reserve_req && !full && ticket == high_water+1'b1) begin
                            committing <= 0;
                            value <= ticket[31:0];
                            addr <= 6'd9 + {issued,1'b0};
                            phase <= Burn;
                        end else if (commit_req && reserved && ticket == high_water &&
                                     commit_bank != bank && commit_occupied == (commit_owner != 0) &&
                                     (!occupied || !commit_occupied || commit_owner == owner_q)) begin
                            committing <= 1;
                            value <= commit_owner;
                            addr <= 6'd8 + {issued,1'b0};
                            phase <= Burn;
                        end else phase <= Failed;
                    end
                end
                Burn: if (otp_start_o) phase <= WaitBurn;
                WaitBurn: if (otp_done_i) phase <= Verify;
                Verify: if (otp_start_o) phase <= Compare;
                Compare: if (otp_done_i) begin
                    if (otp_data_i != {~value,value}) phase <= Failed;
                    else if (revoking) phase <= Revoked;
                    else if (!factory) phase <= Ack;
                    else if (addr == 8) begin
                        root <= 0;
                        value <= 0;
                        phase <= Sealed;
                    end else begin
                        addr <= addr + 1'b1;
                        root <= {root[223:0],32'b0};
                        value <= addr == 7 ? Seal : root[223:192];
                        phase <= Burn;
                    end
                end
                Ack: begin
                    reserved <= !committing;
                    if (committing) begin
                        owner_q <= value;
                        bank_q <= !bank_q;
                        published <= issued;
                    end else issued <= issued + 1'b1;
                    phase <= Idle;
                end
                Revoked: ; // Terminal until reset, then sense KillSlot first.
                Sealed: ; // A new cold scan is mandatory after provisioning.
                default: phase <= Failed;
            endcase
        end
    end
endmodule
`default_nettype wire
