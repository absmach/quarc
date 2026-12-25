// The retained domain survives arbitrary resets of the controller. An
// interrupted inactive-bank write may leave any data whatsoever in that bank.
module policy_store_proof(input wire clk, rst_n, advance, confirm, program_ack,
    input wire [1:0] target, input wire [31:0] verified_version,
    input wire torn, input wire [67:0] debris);
    localparam [33:0] Factory = 34'd1;
    reg [67:0] bank0 = {~Factory,Factory}, bank1 = 0;
    reg [1:0] selector = 2'b10;
    wire [1:0] bank_we, selector_data, state;
    wire [67:0] bank_data;
    wire [31:0] version_floor;
    wire ready, fault, done, denied, selector_we;
    policy_store dut (.*);
    wire [67:0] active = selector[0] ? bank1 : bank0;
    wire [67:0] write_data = torn ? debris : bank_data;
    reg started = 0;
    // Independent request history. Do not assume a fixed write latency.
    reg outstanding, change_state;
    reg [33:0] requested;
    reg delayed_bank, delayed_select;
    always @(posedge clk) begin
        started <= 1;
        if (!started) assume(!rst_n);
        if (!rst_n || (selector_we && program_ack)) begin
            outstanding <= 0;
            delayed_bank <= 0;
            delayed_select <= 0;
        end else if (ready) begin
            outstanding <= advance != confirm;
            change_state <= advance;
            requested <= advance ? {target, active[31:0]} :
                                   {active[33:32], verified_version};
        end else begin
            if (|bank_we && !program_ack) delayed_bank <= 1;
            if (selector_we && !program_ack) delayed_select <= 1;
        end
        if (bank_we[0] && program_ack) bank0 <= write_data;
        if (bank_we[1] && program_ack) bank1 <= write_data;
        if (selector_we && program_ack) selector <= selector_data;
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
        if (started && rst_n && $past(rst_n && !program_ack)) begin
            if ($past(|bank_we)) begin
                assert(bank_we == $past(bank_we));
                assert(bank_data == $past(bank_data));
            end
            if ($past(selector_we)) begin
                assert(selector_we);
                assert(selector_data == $past(selector_data));
            end
        end
        assert(!(selector_we && |bank_we));
        if (selector_we) begin
            assert(selector_data == ~selector);
            assert((selector_data[0] ? bank1 : bank0) == bank_data);
        end
        if (selector_we || |bank_we) begin
            assert(outstanding && bank_data == {~requested,requested});
            if (change_state) begin
                assert(bank_data[31:0] == active[31:0]);
                case (active[33:32])
                    0: assert(bank_data[33:32] == 1);
                    1: assert(bank_data[33:32] >= 2);
                    2: assert(bank_data[33:32] == 3);
                    3: assert(0);
                endcase
            end else begin
                assert(bank_data[33:32] == active[33:32]);
                assert(bank_data[31:0] > active[31:0]);
            end
        end
        cover(selector_we && program_ack && delayed_bank && delayed_select);
        cover(ready && done && state == 2);
        cover(ready && done && version_floor > 1);
    end
endmodule
