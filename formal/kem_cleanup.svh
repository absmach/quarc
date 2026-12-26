// SPDX-License-Identifier: Apache-2.0
// Included inside kem_engine for the composition proof only. The subordinate
// RAM proofs check the erase sequences asserted here at their real ports.
logic cleanup_past = 0;
always @(posedge clk) begin
    cleanup_past <= 1;
    if (!cleanup_past) assume(!rst_n);
    if (cleanup_past) begin
        assert(after_ntt == Idle || after_ntt == ReadPoly ||
               after_ntt == Inv || after_ntt == LoadB);
        if ($past(!rst_n || (wipe_req && !clearing))) assert(state == ScrubStart);
        if (state == ScrubStart)
            assert(sponge.wipe && !ntt_reset_n && scrub_pos == 0 && !ntt_clean);
        if ($past(rst_n && state == ScrubStart)) assert(state == Scrub && scrub_pos == 0);
        if (state == Scrub || clean) begin
            assert(scrub_pos <= 767 && ntt_reset_n && !sponge.start && !sponge.wipe);
            assert(ntt_clean == (scrub_pos >= 258));
            assert(h_clean == (scrub_pos >= 50));
            if (scrub_pos < 50)
                assert(sponge.state == 4'd8 && sponge.pos == scrub_pos && !sponge.perm.busy);
            assert({masks.s,masks.valid,sampler.b0,sampler.b1,sampler.x1_q,
                    sampler.u,sampler.r,cbd_pair,cbd_valid} == 0);
            assert({compare.xq,compare.wq,compare.y,compare.x[0],compare.x[1],compare.x[2],
                    compare.u0,compare.u1,compare.v0,compare.v1,compare.c0,compare.c1,
                    compare.p00,compare.p01,compare.p10,compare.p11,match0,match1} == 0);
            assert({select_and.p00,select_and.p01,select_and.p10,select_and.p11} == 0);
        end
        if (clean) assert(scrub_pos == 767 && ntt_clean && h_clean);
        if ($past(rst_n && state == Scrub)) begin
            if ($past(scrub_pos) == 767) assert(clean);
            else assert(state == Scrub && scrub_pos == $past(scrub_pos) + 1'b1);
        end
    end
end
for (genvar domain = 0; domain < 2; domain++) begin : check_wipe
    wire [7:0] row = {transforms.g_domain[domain].core.layer_q[0],
                      transforms.g_domain[domain].core.cnt_q};
    always @(posedge clk) if (cleanup_past && (state == Scrub || clean)) begin
        assert(!transforms.req && transforms.start == (scrub_pos == 0));
        if (scrub_pos == 0) assert(transforms.op == 4);
        assert(transforms.finished[domain] == (scrub_pos == 257));
        if (scrub_pos >= 1 && scrub_pos <= 256)
            assert(transforms.g_domain[domain].core.wipe && row == scrub_pos - 1);
        else assert(!transforms.g_domain[domain].core.busy_o);
    end
end
