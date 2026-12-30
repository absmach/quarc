// SPDX-License-Identifier: CERN-OHL-P-2.0
// Private evaluation profile. See docs/session.md for byte order and trust boundary.
`timescale 1ns/1ps
`default_nettype none
module quarc_session (
`ifdef QUARC_CHANNEL_SHARED
    output wire sha_active, sha_start, sha_first,
    output wire [511:0] sha_block,
    input wire sha_done,
    input wire [255:0] sha_digest,
`endif
    output wire slot_clean,
    input wire clk, por_n, rst_n, grant, close_session,
    input wire start, authenticated, kem_valid, x_valid,
    input wire [255:0] session0, session1, shared, transcript,
    output wire ready, active, exhausted,
    output logic error,
    output wire [63:0] handle,
    input wire request, decrypt,
    input wire [63:0] requested_handle,
    output wire key_valid,
    output wire [255:0] packet_key
);
    typedef enum logic [1:0] {Idle, Launch, WaitHash, Open} state_t;
    typedef enum logic [1:0] {Extract, Tx, Rx} pass_t;
    typedef enum logic [2:0] {IPad, Message, Tail, OPad, Outer} part_t;
    state_t state;
    pass_t pass;
    part_t part;
    logic [63:0] serial;
    logic [255:0] prk, inner, tx_key, rx_key, context_hash;
    logic [511:0] ikm;
    wire live = por_n && rst_n && grant && !close_session;
    assign exhausted = &serial;
    assign slot_clean = state == Idle;
    assign ready = live && state == Idle && !exhausted;
    assign active = live && state == Open;
    assign handle = active ? serial : 0;
    assign key_valid = active && request && requested_handle == serial;
    assign packet_key = key_valid ? (decrypt ? rx_key : tx_key) : 0;
    wire accept = ready && start && authenticated && kem_valid && x_valid && |shared;

    // Spend the handle even if derivation is interrupted. Never wrap.
    always_ff @(posedge clk) begin
        if (!por_n) serial <= 0;
        else if (accept) serial <= serial + 1'b1;
    end

    // Both agreement engines present byte zero in bits 7:0.
    function automatic [255:0] msb_first(input [255:0] value);
        for (int i=0;i<32;i++) msb_first[255-8*i-:8] = value[8*i+:8];
    endfunction

    // HKDF-SHA-256 with zero salt. Each expansion needs only T(1).
    localparam logic [127:0] Label = "Quarc traffic v1";
    wire [7:0] direction = pass == Tx ? 8'h01 : 8'h02;
    logic [511:0] block_in;
    always_comb begin
        case (part)
            IPad: block_in = {prk,256'b0} ^ {64{8'h36}};
            Message: block_in = pass == Extract ? ikm :
                {Label,context_hash,direction,8'h01,8'h80,40'b0,64'd912};
            Tail: block_in = {8'h80,440'b0,64'd1024};
            OPad: block_in = {prk,256'b0} ^ {64{8'h5c}};
            Outer: block_in = {inner,8'h80,184'b0,64'd768};
            default: block_in = 0;
        endcase
    end
    wire hash_done;
    wire [255:0] digest;
    wire hashing = state == Launch || state == WaitHash;
`ifdef QUARC_CHANNEL_SHARED
    assign sha_active = hashing;
    assign sha_start = state == Launch;
    assign sha_first = part == IPad || part == OPad;
    assign sha_block = block_in;
    assign hash_done = sha_done;
    assign digest = sha_digest;
`else
    quarc_sha256_block hash (
        .clk, .rst_n(live && hashing), .start(state == Launch),
        .first(part == IPad || part == OPad), .load(1'b0),
        .block_in, .done(hash_done), .digest
    );
`endif

    always_ff @(posedge clk) begin
        error <= 0;
        if (!live) begin
            state <= Idle;
            pass <= Extract;
            part <= IPad;
            {prk,inner,tx_key,rx_key,context_hash,ikm} <= 0;
        end else case (state)
            Idle: if (start && ready) begin
                if (!accept) error <= 1;
                else begin
                    ikm <= {msb_first(session0 ^ session1),msb_first(shared)};
                    context_hash <= transcript;
                    state <= Launch;
                end
            end
            Launch: begin
                if (part == Message) ikm <= 0;
                if (part == Outer) inner <= 0;
                state <= WaitHash;
            end
            WaitHash: if (hash_done) begin
                state <= Launch;
                case (part)
                    IPad: part <= Message;
                    Message, Tail: begin
                        if (part == Message && pass == Extract) part <= Tail;
                        else begin inner <= digest; part <= OPad; end
                    end
                    OPad: part <= Outer;
                    Outer: begin
                        part <= IPad;
                        case (pass)
                            Extract: begin prk <= digest; pass <= Tx; end
                            Tx: begin tx_key <= digest; pass <= Rx; end
                            Rx: begin
                                rx_key <= digest;
                                {prk,context_hash} <= 0;
                                state <= Open;
                            end
                            default: ;
                        endcase
                    end
                    default: ;
                endcase
            end
            Open: ; // close_session, reset or grant loss clears both keys
        endcase
    end

`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!por_n);
        else begin
            if (state != Idle) assert(serial != 0);
            if (state == Idle) assert({prk,inner,tx_key,rx_key,context_hash,ikm} == 0);
            if (!live || !request || requested_handle != handle || !active)
                assert(!key_valid && packet_key == 0);
            if (key_valid) assert(handle != 0 && packet_key == (decrypt ? rx_key : tx_key));
            if (!active) assert(handle == 0);
            if (!$past(por_n)) assert(serial == 0);
            else if ($past(accept)) assert(serial > $past(serial));
            else assert(serial == $past(serial));
            if ($past(exhausted && por_n)) assert(exhausted && !ready);
            if (!$past(live)) assert(state == Idle);
            if ($past(state == Idle) && state != Idle)
                assert($past(start && ready && authenticated && kem_valid && x_valid && |shared));
            if (state == Open && $past(state != Open))
                assert($past(state == WaitHash && hash_done && part == Outer && pass == Rx));
            if ($past(active)) assert(state == Open && tx_key == $past(tx_key) && rx_key == $past(rx_key));
        end
    end
`endif
endmodule
`default_nettype wire
