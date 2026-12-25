// The retained domain survives arbitrary resets of the controller. An
// interrupted inactive-bank write may leave any data whatsoever in that bank.
module policy_store_proof(input wire clk, rst_n, advance, confirm,
    input wire [1:0] target, input wire [31:0] verified_version,
    input wire torn, input wire [67:0] debris);
    localparam [33:0] Factory = 34'd1;
    reg [67:0] bank0 = {~Factory,Factory}, bank1 = 0;
    reg [1:0] selector = 2'b10;
    wire [1:0] bank_we, selector_data, state;
    wire [67:0] bank_data;
    wire [31:0] version_floor;
    wire ready, fault, done, denied, selector_we;
    policy_store dut (.program_ack(1'b1), .*);
    wire [67:0] active = selector[0] ? bank1 : bank0;
    wire [67:0] write_data = torn ? debris : bank_data;
    reg started = 0;
    always @(posedge clk) begin
        started <= 1;
        if (!started) assume(!rst_n);
        if (bank_we[0]) bank0 <= write_data;
        if (bank_we[1]) bank1 <= write_data;
        if (selector_we) selector <= selector_data;
        assert(^selector);
        assert(active[67:34] == ~active[33:0]);
        assert(active[31:0] != 0);
        assert(!bank_we[selector[0]]);
        if (ready) assert({state,version_floor} == active[33:0]);
        else assert({state,version_floor} == {34{1'b1}});
        if (!rst_n) assert(!ready && !selector_we && !bank_we);
        if (started) begin
            assert(active[31:0] >= $past(active[31:0]));
            assert(active[33:32] >= $past(active[33:32]));
            if (done) assert($past(rst_n) && !fault);
            if ($past(rst_n && fault)) assert(fault);
        end
        // The publish edge is three clocks after accepting the request.
        // Match it to the original input even if the caller changed it.
        if (selector_we) begin
            assert($past(ready,3));
            assert($past(advance,3) != $past(confirm,3));
            if ($past(advance,3)) begin
                assert(bank_data[31:0] == active[31:0]);
                assert(bank_data[33:32] == $past(target,3));
                case (active[33:32])
                    0: assert(bank_data[33:32] == 1);
                    1: assert(bank_data[33:32] >= 2);
                    2: assert(bank_data[33:32] == 3);
                    3: assert(0);
                endcase
            end else begin
                assert(bank_data[33:32] == active[33:32]);
                assert(bank_data[31:0] == $past(verified_version,3));
                assert(bank_data[31:0] > active[31:0]);
            end
        end
        cover(done && state == 2);
        cover(done && version_floor > 1);
    end
endmodule
