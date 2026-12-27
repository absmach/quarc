// SPDX-License-Identifier: Apache-2.0
// Observe a word of both banks across reset, replacement, denial and abort.
// The reset-cycle bus payload is arbitrary and has no functional effect.
logic past_reset = 0;
logic [2:0] watched_slot;
logic [Width-1:0] watched_index;
wire [$clog2(Depth)-1:0] watched_addr = $clog2(Depth)'((watched_slot - FirstSlot) * Pairs + watched_index);
wire [63:0] contents = {bank0.mem[watched_addr],bank1.mem[watched_addr]};
wire partial = slot == watched_slot &&
               (state == Scrub || (engine_keygen && (active || state == Clean)));
always @(posedge clk) begin
    past_reset <= 1;
    if (!past_reset) begin
        assume(!rst_n);
        if (OmitSlotZero) assume(bus_wdata[31:29] != 0);
        assume(bus_wdata[Width-1:0] < Pairs);
        watched_slot <= bus_wdata[31:29];
        watched_index <= bus_wdata[Width-1:0];
    end else begin
        assert(state <= Scrub && idx < Pairs && watched_index < Pairs);
        if (OmitSlotZero) begin
            assert(watched_slot != 0);
            if (wiping || (engine_keygen && (active || state == Clean))) assert(slot != 0);
        end
        if (state == Load) assert(engine_keygen);
        if (state == Boot || state == BootClean) assert(valid == 0);
        if (state == Boot) begin
            if (watched_addr < addr) assert(contents == 0);
        end else if (!valid[watched_slot] && !partial) assert(contents == 0);
        if (state == Scrub && watched_slot == slot && watched_index < idx)
            assert(contents == 0);
        if (state == BootClean || state == Clean) assert(wipe_req);
        if (state != Idle) assert(!done);
        if ($past(rst_n && state == Clean && !engine_clean)) assert(state == Clean);
        if ($past(rst_n && state == BootClean && !engine_clean)) assert(state == BootClean);
        if (done && !$past(done)) assert($past(commit || (state == Scrub && last && !failed)));
        if (idle) assert({q0,q1} == 0);
    end
end
