// Exclusive bus master during reset. Measure the same read-only memory that
// supplies instructions, then release the bus only after rollback approval.
`default_nettype none
`timescale 1ns/1ps
module boot_guard (
    input wire clk, rst_n,
    input wire [31:0] version,
    input wire [255:0] expected,
    output logic req, we,
    output logic [31:0] addr, wdata,
    input wire gnt, rvalid, err,
    input wire [31:0] rdata,
    output wire verdict, verified,
    input wire boot_allowed, rejected,
    output wire clear_bus, run, failed
);
    localparam logic [31:0] Sha = 32'h1000_0000;
    typedef enum logic [3:0] {Seed, Length, Version, ReadRom, Absorb, Digest,
                              Check, Await, Clear, Execute, Halt} phase_t;
    phase_t phase;
    logic pending, mismatch;
    logic [2:0] idx;
    logic [12:0] pos;
    logic [31:0] word_q;
    logic [19:0] cycles;
    // The mask seed is public and used only on the public image. Reset the
    // bus and sponge before firmware so this seed cannot reach runtime use.
    always_comb begin
        req = rst_n && !pending;
        we = 1;
        addr = Sha + 12;
        wdata = 0;
        case (phase)
            Seed: begin addr = Sha + 44; wdata = {29'd1,idx}; end
            Length: begin addr = Sha + 20; wdata = 32772; end
            Version: wdata = version;
            ReadRom: begin we = 0; addr = {17'b0,pos,2'b0}; end
            Absorb: wdata = word_q;
            Digest: begin we = 0; addr = Sha + 16; end
            default: req = 0;
        endcase
    end

    assign verdict = rst_n && phase == Check;
    assign verified = verdict && !mismatch && version != 0 && expected != 0;
    assign clear_bus = phase == Clear || phase == Halt;
    assign run = rst_n && phase == Execute && boot_allowed && !rejected;
    assign failed = phase == Halt || rejected;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            phase <= Seed;
            pending <= 0;
            mismatch <= 0;
            idx <= 0;
            pos <= 0;
            word_q <= 0;
            cycles <= 0;
        end else if (phase == Execute) begin
            if (!boot_allowed || rejected) phase <= Halt;
        end else if (phase != Halt) begin
            cycles <= cycles + 1'b1;
            if (&cycles || rejected || err || (rvalid && !pending)) begin
                phase <= Halt;
                pending <= 0;
            end else if (phase == Check) begin
                if (verified) phase <= Await;
                else phase <= Halt;
            end
            else if (phase == Await) begin
                if (boot_allowed) phase <= Clear;
            end else if (phase == Clear) phase <= Execute;
            else if (req && gnt) pending <= 1;
            else if (rvalid && pending) begin
                pending <= 0;
                case (phase)
                    Seed: if (idx == 4) begin
                        idx <= 0;
                        phase <= Length;
                    end else idx <= idx + 1'b1;
                    Length: phase <= Version;
                    Version: phase <= ReadRom;
                    ReadRom: begin word_q <= rdata; phase <= Absorb; end
                    Absorb: if (pos == 8191) phase <= Digest;
                            else begin pos <= pos + 1'b1; phase <= ReadRom; end
                    Digest: begin
                        mismatch <= mismatch | (rdata != expected[idx*32+:32]);
                        if (idx == 7) phase <= Check;
                        else idx <= idx + 1'b1;
                    end
                    default: phase <= Halt;
                endcase
            end
        end
    end
`ifdef FORMAL
    // Abstract the ROM and sponge. Count completed transactions independently
    // of the control FSM and require all eight comparisons before execution.
    logic past_valid = 0;
    logic [13:0] reads, writes;
    logic [3:0] comparisons, seeds;
    logic accepted;
    always @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!rst_n);
        if (!rst_n) begin
            reads <= 0;
            writes <= 0;
            comparisons <= 0;
            seeds <= 0;
            accepted <= 0;
        end else begin
            if (pending && rvalid && !err && phase == Seed) seeds <= seeds + 1;
            if (pending && rvalid && !err && phase == ReadRom) reads <= reads + 1;
            if (pending && rvalid && !err && phase == Absorb) writes <= writes + 1;
            if (pending && rvalid && !err && phase == Digest) comparisons <= comparisons + 1;
            if (verified) accepted <= 1;
        end
        if (past_valid) begin
            if (phase != Halt) begin
                assert(phase <= Execute);
                assert(seeds == (phase == Seed ? {1'b0,idx} : 4'd5));
                if (phase == Seed) assert(idx <= 4);
                if (phase < Digest) begin
                    assert(writes == {1'b0,pos});
                    assert(reads == writes + (phase == Absorb));
                    assert(comparisons == 0);
                    if (phase != Seed) assert(idx == 0);
                end else begin
                    assert(reads == 8192 && writes == 8192);
                    if (phase == Digest) assert(comparisons == idx);
                    else assert(comparisons == 8);
                end
                if (phase >= Await) assert(accepted && !mismatch);
            end
            if (run) assert(accepted && boot_allowed && !rejected && !req);
            assert(verdict == (rst_n && phase == Check));
            if (verified) assert(verdict && !mismatch && version != 0 && expected != 0);
            assert(clear_bus == (phase == Clear || phase == Halt));
            if ($past(!rst_n)) assert(phase == Seed && !pending && !mismatch && cycles == 0);
            if (phase >= Check) assert(!pending);
            if (phase == Halt) assert(!pending && !req && !run && failed);
            if ($past(rst_n && phase == Execute && (!boot_allowed || rejected))) assert(phase == Halt);
            if ($past(rst_n && phase == Execute && boot_allowed && !rejected)) assert(phase == Execute);
            if ($past(rst_n && phase < Execute)) begin
                assert(cycles == $past(cycles) + 1'b1);
                if ($past((&cycles) || rejected)) assert(phase == Halt);
            end
            if (req && !we && phase == ReadRom) assert(addr == reads * 4);
            if (phase == Seed && req) assert(addr == Sha+44 && wdata == {29'd1,idx});
            cover(phase == Absorb && pos == 1);
            if (req && we) assert(addr == Sha+44 || addr == Sha+20 || addr == Sha+12);
            if ($past(rst_n && phase == Halt)) assert(phase == Halt);
            if ($past(rst_n && phase < Execute && (err || (rvalid && !pending))))
                assert(phase == Halt);
            if ($past(rst_n && phase == Check && !verified)) assert(phase == Halt);
            if ($past(rst_n && phase == Digest && pending && rvalid &&
                       rdata != expected[idx*32+:32])) assert(mismatch || phase == Halt);
        end
    end
`endif
endmodule
`default_nettype wire
