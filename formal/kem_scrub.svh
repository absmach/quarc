// SPDX-License-Identifier: Apache-2.0
// A single arbitrary address represents every word of each RAM.
// Writes during operation may contain any data. Reset restarts the
// proof from an empty cleared prefix, including mid-scrub resets.
(* anyconst *) logic [9:0] watch;
wire [7:0] coeff = watch[7:0];
wire [2:0] lane = watch[2:0];
logic past_valid = 0;
always @(posedge clk) begin
    past_valid <= 1;
    assume(watch < 768);
    if (!past_valid) assume(!rst_n);
    if (past_valid) begin
        assert(after_ntt == Idle || after_ntt == ReadPoly ||
               after_ntt == Inv || after_ntt == LoadB);
        if ($past(!rst_n || (wipe_req && !clearing))) assert(state == ScrubStart);
        if (state == ScrubStart) assert(scrub_pos == 0 && num == 0 && !ntt_clean);
        if ($past(rst_n && state == ScrubStart)) assert(state == Scrub);
        if ($past(rst_n && state == Scrub && scrub_pos < 767))
            assert(state == Scrub && scrub_pos == $past(scrub_pos) + 1'b1);
        if (state == Scrub) begin
            assert(ntt_reset_n && !n_write);
            if (scrub_pos == 0) assert(n_op == 4 && !ntt_clean);
            if (ntt_clean && !$past(ntt_clean)) assert($past(n_done && state == Scrub));
        end
        if (clearing) begin
            assert(scrub_pos <= 767);
            if (scrub_pos < 767) assert(num == scrub_pos);
            assert({holding,packed_bits,noise0,noise1,checking,ok0,ok1,
                    bit0,bit1,pair0,pair1} == 0);
            if (clean || watch < scrub_pos) assert(vec[watch] == 0);
            if (clean || coeff < scrub_pos) assert(acc[coeff] == 0);
            if (clean || lane < scrub_pos)
                assert({d[lane],z[lane],sigma[lane],message[lane],
                        candidate[lane],fallback[lane],rho[lane],digest[lane]} == 0);
        end
        if (clean) begin
            assert(scrub_pos == 767 && ntt_clean && vec_q == 0);
            assert(!done && !pair_valid && !key_ready);
            if (!$past(clean))
                assert($past(state == Scrub && scrub_pos == 767 && ntt_clean && h_clean));
        end
    end
end
