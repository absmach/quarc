// SPDX-License-Identifier: CERN-OHL-P-2.0
// Included in kem_engine for the SKY130 implementation only.
// Vector accesses already have one cycle of latency. Split at word 512.
wire vec_rd = (state == LoadB || state == Transfer || state == TransferRead) && col < 3;
wire receiving = (state == Receive && key_valid || state == ReceiveHigh) && num < 384;
wire vec_wr = state == Scrub || receiving || (state == StorePoly && phase == Secret);
wire [9:0] vec_wa = state == Scrub ? scrub_pos :
                    receiving ? {num[8:0],state == ReceiveHigh} : vec_addr;
wire [23:0] vec_wd = state == Scrub ? 0 : receiving ? received : n_out;
// Flush the read ports with cleared row zero while writing the last row.
// Word 767 belongs to vector_hi, and the accumulator writes word 255.
wire flush_ports = state == Scrub && scrub_pos == 767;
wire [31:0] vec_lo, vec_hi;
quarc_kem_ram #(.Depth(512)) vector_lo (
    .clk(clk), .rd(flush_ports || (vec_rd && !vec_addr[9])),
    .ra(flush_ports ? 9'd0 : vec_addr[8:0]),
    .wr(vec_wr && !vec_wa[9]), .wa(vec_wa[8:0]), .wd({8'b0,vec_wd}), .q(vec_lo));
quarc_kem_ram #(.Depth(256)) vector_hi (
    .clk(clk), .rd(flush_ports || (vec_rd && vec_addr[9])),
    .ra(flush_ports ? 8'd0 : vec_addr[7:0]),
    .wr(vec_wr && vec_wa[9]), .wa(vec_wa[7:0]), .wd({8'b0,vec_wd}), .q(vec_hi));
assign vec_q = vec_lo[23:0] | vec_hi[23:0];

// Schedule the accumulator read in the state preceding each consumer.
// At a polynomial boundary k wraps to zero on the write to word 255.
wire acc_step = state == Pack ||
                (state == RangeWait && range_valid && !checking) ||
                (state == StorePoly && k == 255 && phase == Product) ||
                (state == Coeff && k == 255 && phase == Decrypt && row == 3) ||
                (state == MsgWait && cbd_valid && k == 255);
wire acc_rd = acc_step || state == PackWord || state == MsgBit ||
              (state == MsgWait && !cbd_valid) ||
              (state == ReadPoly && (phase == Product || phase == Decrypt)) ||
              (state == UnpackWord && bits_left >= width &&
               (checking || (phase == Decrypt && row == 3)));
wire [7:0] acc_ra = acc_step ? k + 1'b1 : k;
wire acc_wr = state == Scrub || (state == StorePoly && phase != Secret) ||
              (state == NoiseWait && cbd_valid && phase == Encrypt) ||
              (state == Coeff && phase == Decrypt && row == 3) ||
              (state == MsgWait && cbd_valid);
wire [23:0] acc_wd = state == Scrub ? 0 :
                     state == StorePoly ? (phase == ErrorPoly ? n_out : add_pair(sum,n_out)) :
                     state == NoiseWait ? cbd_pair :
                     state == Coeff ? {minus_q(0,sum[23:12]),minus_q(decompressed,sum[11:0])} :
                     add_pair(sum,msg_pair);
wire [31:0] acc_out;
quarc_kem_ram #(.Depth(256)) accumulator (
    .clk(clk), .rd(flush_ports || acc_rd), .ra(flush_ports ? 8'd0 : acc_ra), .wr(acc_wr),
    .wa(state == Scrub ? scrub_pos[7:0] : k), .wd({8'b0,acc_wd}), .q(acc_out));
assign sum = acc_out[23:0];

// Public memory reads alternate between idle MMIO and active engine access.
// Keep the cursor stable during sponge backpressure. Padding consumes no word.
wire unpack_rd = state == Unpack || state == Coeff || state == FoldWait;
wire [8:0] hash_ra = state == HashStart ? 0 :
    cursor + 9'(h_ready && push && (hash == HashPk || num >= 8));
wire hashing = state == HashStart || state == Absorb;
wire transfer_rd = (state == Transfer || state == TransferRead) && num >= 396;
wire pk_rd = (hashing && hash == HashPk && hash_ra < 296) ||
             (unpack_rd && width == 12 && cursor < 296) || transfer_rd;
wire ct_rd = (hashing && hash == Reject && hash_ra < 272) ||
             (unpack_rd && width != 12 && cursor < 272);
// The public encoding starts at pair 396 in the private slot stream.
wire [7:0] public_pair_index = 8'(num - 10'd396);
wire [8:0] pk_ra = pk_re ? pk_addr : hashing ? hash_ra :
                   state == Transfer ? {public_pair_index,1'b0} : cursor;
wire [8:0] ct_ra = ct_re ? ct_read_addr : hashing ? hash_ra : cursor;
wire pk_wr = pk_we || (state == PackWord && keygen) ||
             (state == PublicDigest && hash == Expand && num < 8) ||
             (state == Receive && key_valid && num >= 396) ||
             (state == ReceiveHigh && num >= 396);
wire [8:0] pk_wa = pk_we ? pk_write_addr : state == PackWord ? cursor :
                   state == PublicDigest ? {6'd36,word_idx} :
                   {public_pair_index,state == ReceiveHigh};
wire [31:0] pk_wd = pk_we ? ct_data : state == PackWord ? packed_bits[31:0] :
                    state == PublicDigest ? public_word : state == Receive ? key0 : holding[63:32];
wire ct_wr = ct_we || (state == PackWord && encaps);
quarc_kem_ram #(.Depth(296)) public_key (
    .clk(clk), .rd(pk_re || pk_rd), .ra(pk_ra), .wr(pk_wr),
    .wa(pk_wa), .wd(pk_wd), .q(pk_word));
quarc_kem_ram #(.Depth(272)) ciphertext (
    .clk(clk), .rd(ct_re || ct_rd), .ra(ct_ra), .wr(ct_wr),
    .wa(ct_we ? ct_addr : cursor), .wd(ct_we ? ct_data : packed_bits[31:0]), .q(ct_word));
logic pk_host_q, ct_host_q;
always_ff @(posedge clk) begin
    pk_host_q <= rst_n && pk_re;
    ct_host_q <= rst_n && ct_re;
end
assign pk_data = pk_host_q ? pk_word : 0;
assign ct_result = ct_host_q ? ct_word : 0;
`ifndef SYNTHESIS
// Match each consumer to the actual request from the preceding cycle.
logic [8:0] pending_pk, pending_ct;
logic [7:0] pending_acc;
logic pk_pending, ct_pending, acc_pending;
always @(posedge clk) begin
    pending_pk <= pk_ra;
    pending_ct <= ct_ra;
    pending_acc <= acc_ra;
    pk_pending <= pk_rd;
    ct_pending <= ct_rd;
    acc_pending <= acc_rd;
end
always @(posedge clk) if (rst_n) begin
    if ((state == PackFetch || state == RangeStart ||
         (state == StorePoly && (phase == Product || phase == Decrypt)) ||
         (state == Coeff && phase == Decrypt && row == 3) ||
         (state == MsgWait && cbd_valid)) && !(acc_pending && pending_acc == k))
        $fatal(1,"Accumulator prefetch mismatch");
    if (((state == Absorb && hash == HashPk && !h_last) ||
         (state == UnpackWord && bits_left < width && width == 12) ||
         ((state == TransferHigh || state == TransferLatch) && num >= 396)) &&
        !(pk_pending && pending_pk == cursor)) $fatal(1,"Public key prefetch mismatch");
    if (((state == Absorb && hash == Reject && num >= 8 && !h_last) ||
         (state == UnpackWord && bits_left < width && width != 12)) &&
        !(ct_pending && pending_ct == cursor)) $fatal(1,"Ciphertext prefetch mismatch");
    if ((pk_re && pk_rd) || (ct_re && ct_rd)) $fatal(1,"KEM read conflict");
    if (vec_wr && vec_wa >= 768) $fatal(1,"KEM vector overflow");
end
`endif
