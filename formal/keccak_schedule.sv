// SPDX-License-Identifier: Apache-2.0
// Check the public schedule against repeated application of the row map.
// Randomness may stall at any chi step and reset may interrupt any round.
module keccak_schedule (
    input wire clk, rst_n, start, rnd_valid
);
    keccak_masked dut (
        .clk(clk), .rst_n(rst_n), .start(start), .rnd_valid(rnd_valid),
        .rnd('0), .rnd_ready(), .busy(), .done(), .s_we(1'b0), .s_xor(1'b0),
        .s_addr('0), .s_wdata0('0), .s_wdata1('0), .s_rdata0(), .s_rdata1()
    );
    function automatic logic [2:0] source_row(input logic [2:0] x,y);
        return 3'(({1'b0,x} + {y,1'b0}) % 4'd5);
    endfunction
    function automatic logic [4:0] lane(input logic [1:0] layout, input logic [2:0] x,y);
        logic [2:0] row;
        row = y;
        for (int i=0; i<3; i++)
            if (i < layout) row = source_row(x,row);
        return 5'(x) + 5'd5 * row;
    endfunction

    logic past_valid = 0;
    wire [2:0] source = source_row(dut.x,dut.y);
    wire [1:0] layout = dut.round[1:0];
    always @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!rst_n);
        else begin
            assert(dut.x < 5 && dut.y < 5);
            assert(dut.theta_addr == lane(layout,dut.x,dut.y));
            assert(dut.load_addr == lane(layout,dut.x,source));
            assert(dut.rotation == dut.rho_offset(dut.x,source));
            assert(dut.chi_addr == lane(layout + 2'd1,source,dut.y));
            if (dut.wb) begin
                assert(dut.wb_addr == $past(dut.chi_addr));
                assert(dut.wb_iota == $past(source == 0 && dut.y == 0));
            end
        end
    end
endmodule
