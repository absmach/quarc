// SPDX-License-Identifier: Apache-2.0
// The instruction bus grants every request and replies on the next clock.
// Permit arbitrary data and faults, including when a stale reply is present.
`default_nettype none
module fetch_stage_proof(
    input wire clk, live, req, rom_valid, rom_err,
    input wire [31:0] addr, rom_data
);
    wire gnt, valid, err, rom_req;
    wire [31:0] data, rom_addr;
    quarc_fetch_stage dut (.*);
    logic [1:0] history = 0;
    always @(posedge clk) begin
        history <= {history[0],1'b1};
        if (!history[0]) assume(!live);
        assert(gnt == (live && req));
        if (!live) assert(!rom_req && !valid && !err && data == 32'h13);
        if (!valid) assert(!err && data == 32'h13);
        if (history[0]) begin
            assert(rom_req == (live && $past(live && req)));
            if (rom_req) assert(rom_addr == $past(addr));
            if ($past(rom_req)) assume(rom_valid);
            if (!$past(live)) assert(!valid && !rom_req);
        end
        if (history[1]) begin
            assert(valid == (live && $past(live) && $past(live && req,2)));
            if (valid) assert(data == rom_data && err == rom_err);
            cover(valid && err && rom_req && gnt);
            cover(valid && !err && !rom_req);
            cover(!live && $past(rom_req && gnt) && rom_valid);
            cover(live && !$past(live) && rom_valid && !valid && gnt);
        end
    end
endmodule
`default_nettype wire
