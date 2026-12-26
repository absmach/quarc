// SPDX-License-Identifier: Apache-2.0
// Observe actual RAM contents at a symbolic address. Inputs and initial
// memory contents are unconstrained. Each proof starts under reset.
module ntt_scrub (
    input wire clk, rst_n, start, req, we,
    input wire [2:0] op,
    input wire [8:0] addr,
    input wire [11:0] data
);
    wire busy, done;
    ntt_core dut (
        .clk_i(clk), .rst_ni(rst_n), .start_i(start), .op_i(ntt_pkg::ntt_op_e'(op)),
        .busy_o(busy), .done_o(done), .host_req_i(req), .host_we_i(we),
        .host_addr_i(addr), .host_wdata_i(data), .host_rdata_o()
    );
    logic past_valid = 0;
    logic [7:0] watch;
    wire [7:0] row = {dut.layer_q[0],dut.cnt_q};
    wire [23:0] words = {dut.gen_bank[0].u_ram.mem[watch],dut.gen_bank[1].u_ram.mem[watch]};
    always @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) begin
            assume(!rst_n);
            watch <= addr[7:0];
        end else if (rst_n) begin
            if (dut.op_q == ntt_pkg::OpWipe && busy) assert(dut.wipe);
            if (dut.wipe) begin
                if (row > 0) assert({dut.gen_bank[0].u_ram.mem[0],
                                     dut.gen_bank[1].u_ram.mem[0]} == 0);
                assert(busy && !done && dut.op_q == ntt_pkg::OpWipe);
                if (watch < row) assert(words == 0);
            end
            if (done && dut.op_q == ntt_pkg::OpWipe) begin
                assert(words == 0 && dut.bank_rdata[0] == 0 && dut.bank_rdata[1] == 0);
                assert({dut.a0_q,dut.a1_q,dut.out_x_q,dut.out_y_q,dut.m00_q,dut.m01_q} == 0);
                assert({dut.u_mul.a_q,dut.u_mul.b_q,dut.u_mul.prod_q,dut.u_mul.prod2_q,
                        dut.u_mul.quot_q,dut.mul_r} == 0);
                assert({dut.pipe_q[0].side,dut.pipe_q[1].side,
                        dut.pipe_q[2].side,dut.pipe_q[3].side} == 0);
            end
            if ($past(rst_n && start && !busy && op == ntt_pkg::OpWipe))
                assert(dut.wipe && row == 0);
            if ($past(rst_n && dut.wipe)) begin
                if ($past(row) == 255) assert(done && dut.op_q == ntt_pkg::OpWipe);
                else assert(dut.wipe && row == $past(row) + 1'b1);
            end
        end
    end
endmodule

module sponge_scrub (
    input wire clk, rst_n, wipe, start, push, last, pop,
    input wire [5:0] rate,
    input wire [63:0] data, rnd
);
    wire clean;
    kem_sponge dut (
        .clk(clk), .rst_n(rst_n), .wipe(wipe), .start(start),
        .push(push), .last(last), .pop(pop), .rate(rate), .din(data), .rnd(rnd),
        .ready(), .valid(), .clean(clean), .dout()
    );
    logic past_valid = 0;
    logic [5:0] watch;
    wire [4:0] lane = watch[5:1];
    wire [63:0] word0 = dut.perm.u_share0.mem[lane];
    wire [63:0] word1 = dut.perm.u_share1.mem[lane];
    wire [63:0] halves = watch[0] ? {word0[63:32],word1[63:32]} :
                                    {word0[31:0],word1[31:0]};
    // Count uninterrupted wipe writes independently of the sponge FSM.
    // A new start cancels this obligation and begins another permutation.
    logic [5:0] count;
    logic monitoring;
    always @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) begin
            assume(!rst_n);
            assume(rate < 50);
            watch <= rate;
        end else if (monitoring) begin
            assert(count <= 50);
            assert(clean == (count == 50));
            assert(!dut.perm.busy);
            if (count < 50) assert(dut.state == 4'd8 /* Erase */ && dut.pos == count);
            if (watch < count) assert(halves == 0);
            assert({dut.perm.u_share0.par,dut.perm.u_share1.par,
                    dut.perm.u_share0.row,dut.perm.u_share1.row} == 0);
            assert({dut.perm.u_and.p00,dut.perm.u_and.p01,
                    dut.perm.u_and.p10,dut.perm.u_and.p11} == 0);
        end
        if (past_valid) assert(watch < 50);
        if (!rst_n || wipe) begin
            count <= 0;
            monitoring <= 1;
        end else if (start) monitoring <= 0;
        else if (monitoring && count < 50) count <= count + 1'b1;
    end
endmodule
