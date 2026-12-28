// SPDX-License-Identifier: CERN-OHL-P-2.0
// One fixed ML-KEM-768 record. See docs/key-record.md for the two private
// trust interfaces. Only the media port may cross into untrusted storage.
`timescale 1ns/1ps
`default_nettype none
module quarc_key_record #(
    parameter integer TimeoutBits = 20
) (
    input wire clk, rst_n, grant, abort_op, request,
    input wire [1:0] op, // 0 restore, 1 replace, 2 retire
    input wire [31:0] owner,
    input wire [63:0] expected_epoch,
    output wire ready, staged,
    input wire publish,
    output logic done, error,
    // Exclusive device key and rollback-protected metadata.
    input wire root_valid, anchor_valid, occupied, bank,
    input wire [255:0] root_key,
    input wire [31:0] saved_owner,
    input wire [63:0] epoch, high_water,
    output wire reserve_req, commit_req, commit_bank, commit_occupied,
    output wire [63:0] ticket,
    output wire [31:0] commit_owner,
    input wire anchor_ack, anchor_error,
    // Private stream to/from a trusted slot enforcer.
    input wire in_valid, out_ready,
    input wire [63:0] in_pair,
    output wire in_ready, out_valid,
    output wire [63:0] out_pair,
    // Rewritable, untrusted banks of 273 blocks each. One transfer at a time.
    output wire media_req, media_write, media_bank,
    output wire [8:0] media_index,
    output wire [127:0] media_wdata,
    input wire media_idle, media_done, media_error,
    input wire [127:0] media_rdata
);
    localparam logic [1:0] Restore = 0, Store = 1, Retire = 2;
    localparam logic [8:0] Last = 271, Tag = 272;
    typedef enum logic [4:0] {
        Scrub, Drain, Idle, Reserve, BeginHash, WaitHash, Mask, WaitMask,
        First, Second, ReadBlock, Counter, WaitCounter, Multiply, WriteBlock,
        Verify, Advance, Finalize, CheckTag, Fetch, EmitFirst, EmitSecond,
        Staged, Commit, Confirm
    } phase_t;
    typedef enum logic [1:0] {Header, Payload, Length} hash_t;
    phase_t phase;
    hash_t kind;
    logic [TimeoutBits-1:0] elapsed;
    logic [1:0] action;
    logic [8:0] idx;
    logic [31:0] client;
    logic [63:0] version, prior, old_high;
    logic active_bank, was_valid;
    logic [255:0] key;
    logic [127:0] h, mask, data, sealed_block, y, v, x, z, q;
    logic [4:0] step;

    wire active = phase != Idle && phase != Scrub && phase != Drain;
    wire reading = action == Restore;
    wire retiring = action == Retire;
    wire transfer = phase == ReadBlock || phase == CheckTag ||
                    phase == WriteBlock || phase == Verify;
    wire updating = phase == Reserve || phase == Commit;
    wire wait_io = transfer || updating || phase == First || phase == Second ||
                   phase == EmitFirst || phase == EmitSecond || phase == Staged || phase == Drain;
    wire timeout = wait_io && (&elapsed);
    wire trusted = grant && root_valid && anchor_valid && !abort_op && !anchor_error;
    wire same = epoch == prior && bank == active_bank && occupied == was_valid &&
                (!occupied || saved_owner == client) &&
                high_water == ((reading || phase == Reserve) ? old_high : version);
    wire published = epoch == version && high_water == version &&
                     bank != active_bank && occupied == !retiring &&
                     saved_owner == (retiring ? 32'b0 : client);
    wire valid_context = trusted && owner == client && expected_epoch == prior &&
                         (phase == Confirm ? published : same);
    wire fault = timeout || media_error || (media_done && !transfer) ||
                 (anchor_ack && !updating) || !valid_context;
    wire live = rst_n && active && !fault;
    assign ready = rst_n && phase == Idle && media_idle && !media_done && !anchor_ack;
    assign staged = live && phase == Staged;
    assign reserve_req = live && phase == Reserve;
    assign commit_req = live && phase == Commit;
    assign commit_occupied = commit_req && !retiring;
    assign commit_owner = commit_occupied ? client : 0;
    assign commit_bank = commit_req && !active_bank;
    assign ticket = reserve_req || commit_req ? version : 0;
    assign media_req = live && transfer;
    assign media_write = media_req && phase == WriteBlock;
    assign media_index = media_req ? idx : 0;
    assign media_bank = media_req && (reading ? active_bank : !active_bank);
    assign media_wdata = media_write ? sealed_block : 0;
    assign in_ready = live && (phase == First || phase == Second);
    assign out_valid = live && (phase == EmitFirst || phase == EmitSecond);
    assign out_pair = !out_valid ? 0 : phase == EmitFirst ? q[127:64] : q[63:0];

    // SP 800-38D, 96-bit IV, one AAD block, 272 complete data blocks.
    wire [95:0] iv = {32'h514b3031,version};
    wire [127:0] aad = {32'h514b3031,client,32'h01010e00,31'b0,reading ? active_bank : !active_bank};
    wire aes_done;
    wire [127:0] aes_out;
    wire [31:0] ctr = {23'b0,idx} + 32'd2;
    quarc_aes256 aes (
        .clk, .rst_n(live), .key,
        .start(phase == BeginHash || phase == Mask || phase == Counter),
        .block_in(phase == BeginHash ? 128'b0 : {iv,phase == Mask ? 32'd1 : ctr}),
        .done(aes_done), .block_out(aes_out)
    );
    // Four bits of the GHASH product per cycle, MSB first.
    logic [127:0] vz, zz;
    always_comb begin
        vz = v;
        zz = z;
        for (integer j=0;j<4;j++) begin
            zz = zz ^ (vz & {128{x[127-j]}});
            vz = (vz >> 1) ^ (128'he1000000000000000000000000000000 & {128{vz[0]}});
        end
    end
    // No plaintext stream until the full record authenticates. Reset
    // restarts the entire scrub, including a partially filled buffer.
    logic [127:0] quarantine [0:271];
    always_ff @(posedge clk) begin
        if (rst_n && phase == Scrub) quarantine[idx] <= 0;
        else if (live && reading && phase == WaitCounter && aes_done)
            quarantine[idx] <= data ^ aes_out;
        if (live && phase == Fetch) q <= quarantine[idx];
        else if (!live || (phase != EmitFirst && phase != EmitSecond)) q <= 0;
    end

    always_ff @(posedge clk) begin
        done <= 0;
        error <= 0;
        if (!rst_n || (active && fault) || phase == Scrub || phase == Drain) begin
            elapsed <= 0;
            action <= 0;
            client <= 0;
            prior <= 0;
            version <= 0;
            old_high <= 0;
            active_bank <= 0;
            was_valid <= 0;
            key <= 0;
            {h,mask,data,sealed_block,y,v,x,z} <= '0;
            step <= 0;
            kind <= Header;
            idx <= 0;
            phase <= Scrub;
            if (rst_n && phase == Scrub) begin
                if (idx == Last) phase <= Drain;
                else idx <= idx + 1'b1;
            end else if (rst_n && phase == Drain) begin
                phase <= Drain;
                if (media_idle && !media_done && !anchor_ack) phase <= Idle;
                else if (timeout) begin
                    error <= 1;
                    elapsed <= elapsed;
                end else elapsed <= elapsed + 1'b1;
            end else if (rst_n) error <= 1;
        end else begin
            if (wait_io) elapsed <= elapsed + 1'b1;
            else elapsed <= 0;
            case (phase)
                Idle: if (request && ready) begin
                    if (!trusted || media_error || op == 3 || epoch != expected_epoch ||
                        high_water < epoch || (occupied && (saved_owner != owner || epoch == 0)) ||
                        (!occupied && op != Store) || (op != Restore && (&high_water)))
                        error <= 1;
                    else begin
                        action <= op;
                        client <= owner;
                        prior <= epoch;
                        old_high <= high_water;
                        active_bank <= bank;
                        was_valid <= occupied;
                        key <= op == Retire ? 0 : root_key;
                        if (op == Restore) begin
                            version <= epoch;
                            phase <= BeginHash;
                        end else begin
                            version <= high_water + 1'b1;
                            phase <= Reserve;
                        end
                    end
                end
                Reserve: if (anchor_ack) begin
                    elapsed <= 0;
                    if (retiring) phase <= Staged;
                    else phase <= BeginHash;
                end
                BeginHash: phase <= WaitHash;
                WaitHash: if (aes_done) begin h <= aes_out; phase <= Mask; end
                Mask: phase <= WaitMask;
                WaitMask: if (aes_done) begin
                    mask <= aes_out;
                    x <= aad;
                    v <= h;
                    phase <= Multiply;
                end
                Multiply: begin
                    v <= vz;
                    z <= zz;
                    x <= x << 4;
                    step <= step + 1'b1;
                    if (&step) begin
                        y <= zz;
                        z <= 0;
                        if (kind == Length) phase <= Finalize;
                        else if (kind == Header) begin
                            if (reading) phase <= ReadBlock;
                            else phase <= First;
                        end else if (reading) phase <= Advance;
                        else phase <= WriteBlock;
                    end
                end
                First: if (in_valid) begin data[127:64] <= in_pair; phase <= Second; elapsed <= 0; end
                Second: if (in_valid) begin data[63:0] <= in_pair; phase <= Counter; end
                ReadBlock: if (media_done) begin data <= media_rdata; phase <= Counter; end
                Counter: phase <= WaitCounter;
                WaitCounter: if (aes_done) begin
                    // Keep the storage write mux separate from plaintext.
                    if (!reading) sealed_block <= data ^ aes_out;
                    data <= 0;
                    x <= y ^ data ^ (reading ? 128'b0 : aes_out);
                    kind <= Payload;
                    v <= h;
                    phase <= Multiply;
                end
                WriteBlock: if (media_done) begin phase <= Verify; elapsed <= 0; end
                Verify: if (media_done) begin
                    elapsed <= 0;
                    if (media_rdata == sealed_block) begin
                        if (idx == Tag) phase <= Staged;
                        else phase <= Advance;
                    end else begin error <= 1; phase <= Scrub; idx <= 0; end
                end
                Advance: begin
                    idx <= idx + 1'b1;
                    if (idx == Last) begin
                        kind <= Length;
                        x <= y ^ {64'd128,64'd34816};
                        v <= h;
                        phase <= Multiply;
                    end else if (reading) phase <= ReadBlock;
                    else phase <= First;
                end
                Finalize: begin
                    sealed_block <= mask ^ y;
                    if (reading) phase <= CheckTag;
                    else phase <= WriteBlock;
                end
                CheckTag: if (media_done) begin
                    idx <= 0;
                    if (media_rdata == sealed_block) phase <= Fetch;
                    else begin error <= 1; phase <= Scrub; end
                end
                Fetch: phase <= EmitFirst;
                EmitFirst: if (out_ready) begin phase <= EmitSecond; elapsed <= 0; end
                EmitSecond: if (out_ready) begin
                    if (idx == Last) begin
                        done <= 1;
                        phase <= Scrub;
                        idx <= 0;
                    end else begin idx <= idx + 1'b1; phase <= Fetch; end
                end
                Staged: if (publish) begin phase <= Commit; elapsed <= 0; end
                Commit: if (anchor_ack) phase <= Confirm;
                Confirm: begin done <= 1; phase <= Scrub; idx <= 0; end
                default: begin error <= 1; phase <= Scrub; idx <= 0; end
            endcase
        end
    end
endmodule
`default_nettype wire
