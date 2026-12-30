// SPDX-License-Identifier: CERN-OHL-P-2.0
// RFC 7748 X25519. Byte zero of every private and public port is [7:0].
// Only public_key may leave the trusted boundary. Use shared only for a KDF.
`timescale 1ns/1ps
`default_nettype none
module quarc_x25519 (
    output wire x_clean,
    input wire clk, rst_n, grant, abort_op, start, public_op,
    // RFC 7748 discards the high peer bit and overrides five scalar bits.
    /* verilator lint_off UNUSEDSIGNAL */
    input wire [255:0] scalar, peer,
    /* verilator lint_on UNUSEDSIGNAL */
    output wire ready, done, error,
    output wire [255:0] public_key, shared
);
    typedef enum logic [3:0] {Scrub, Idle, Init, Swap, SwapNext, Dispatch, Column, Combine,
        Emit, Linear, Wrap, Normalize, Trial, Store, Result} phase_t;
    typedef enum logic [1:0] {Add, Sub, Mul} op_t;
    typedef enum logic [2:0] {X, Z, U, W, A, B, BASE} reg_t;
    phase_t phase;
    reg_t left, right, dst;
    op_t op;
    logic [254:0] k, acc, trial;
    logic [7:0] round_no;
    logic [6:0] sweep;
    logic [4:0] step, digit;
    logic [3:0] column;
    logic previous, publish, pending, second;
    wire live = rst_n && grant && !abort_op;
    assign x_clean = phase == Idle;
    assign ready = live && phase == Idle;
    wire ending = live && phase == Result;
    assign done = ending && |acc;
    assign error = ending && !(|acc);
    assign public_key = done && publish ? {1'b0,acc} : 0;
    assign shared = done && !publish ? {1'b0,acc} : 0;

    // Fixed register allocation for (X2,Z2), (X3,Z3) and two temporaries.
    // The last scalar bit is clamped to zero, so the final swap is a no-op.
    always_comb begin
        op = Mul;
        case (step)
            0:  begin dst=A; left=X; right=Z; op=Add; end
            1:  begin dst=B; left=X; right=Z; op=Sub; end
            2:  begin dst=X; left=U; right=W; op=Add; end
            3:  begin dst=Z; left=U; right=W; op=Sub; end
            4:  begin dst=Z; left=Z; right=A; end
            5:  begin dst=X; left=X; right=B; end
            6:  begin dst=U; left=Z; right=X; op=Add; end
            7:  begin dst=W; left=Z; right=X; op=Sub; end
            8:  begin dst=U; left=U; right=U; end
            9:  begin dst=W; left=W; right=W; end
            10: begin dst=W; left=W; right=BASE; end
            11: begin dst=A; left=A; right=A; end
            12: begin dst=B; left=B; right=B; end
            13: begin dst=X; left=A; right=B; end
            14: begin dst=Z; left=A; right=B; op=Sub; end
            15: begin dst=B; left=Z; right=A; end
            16: begin dst=B; left=A; right=B; op=Add; end
            17: begin dst=Z; left=Z; right=B; end
            // Square and multiply by the fixed exponent p-2 = 2^255-21.
            18: begin dst=A; left=A; right=A; end
            19: begin dst=A; left=A; right=Z; end
            default: begin dst=X; left=X; right=A; end
        endcase
    end

    // Fifteen radix-2^17 limbs per field element, padded to a 16-word stride.
    // Always visit both sides of each swap in the same address order.
    logic [16:0] bank[0:111];
    logic [16:0] saved, lq, rq;
    wire [3:0] i = digit[3:0];
    wire [3:0] other = column >= i ? column-i : column-i-1'b1;
    wire [6:0] la = phase == Swap ? {2'b0,second,column} :
                    {left, phase == Column ? i : column};
    wire [6:0] ra = phase == Swap ? {2'b01,second,column} :
                    {right, phase == Column ? other : column};
    wire [16:0] l = bank[la], r = bank[ra];
    wire swap_pair = previous != k[254];
    wire [16:0] one = column == 0 ? 17'd1 : 0;
    wire [16:0] factor = step == 15 ? (other == 0 ? 17'd121665 : 0) :
                         step == 19 && (round_no == 4 || round_no == 2) ?
                         (other == 0 ? 17'd1 : 0) : r;

    // Convolution terms at degree j+15 wrap back to j with weight 19.
    // At most 15 products per column. Accumulate before applying the weight.
    logic [33:0] product;
    logic [37:0] low, high;
    logic [42:0] total;
    logic [30:0] carry;
    wire [42:0] weighted = {1'b0,high,4'b0} + {4'b0,high,1'b0} + {5'b0,high};
    wire [19:0] twice_p = column == 0 ? 20'd262106 : 20'd262142;
    wire [19:0] linear_sum = {3'b0,l} + {17'b0,carry[2:0]} +
                             (op == Sub ? twice_p - {3'b0,r} : {3'b0,r});
    wire [31:0] folded = {15'b0,acc[16:0]} + {1'b0,carry};
    wire [17:0] test_sum = {1'b0,acc[16:0]} + (column == 0 ? 18'd19 : {17'b0,carry[0]});
    wire [16:0] canonical = carry[0] ? trial[16:0] : acc[16:0];

    always_ff @(posedge clk) begin
        if (phase == Scrub) bank[sweep] <= 0;
        else if (live) case (phase)
            Init: case (digit)
                0: bank[{X,column}] <= one;
                1: bank[{W,column}] <= one;
                2: bank[{U,column}] <= acc[16:0];
                default: bank[{BASE,column}] <= acc[16:0];
            endcase
            Swap: bank[la] <= swap_pair ? r : l;
            SwapNext: bank[{2'b01,second,column}] <= saved;
            Store: bank[{dst,column}] <= canonical;
            default: ;
        endcase
    end

    // Pipeline the memory reads and the single 17 x 17 multiplier.
    always_ff @(posedge clk) begin
        if (live && phase == Column) begin
            lq <= step == 18 && round_no == 254 ? (i == 0 ? 17'd1 : 0) : l;
            rq <= step == 18 && round_no == 254 ? (other == 0 ? 17'd1 : 0) : factor;
            product <= lq * rq;
        end else begin
            lq <= 0; rq <= 0; product <= 0;
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n || (!live && phase != Scrub && phase != Idle) || phase == Result) begin
            if (rst_n && phase == Result) phase <= Idle;
            else phase <= Scrub;
            {k,acc,trial,saved,low,high,total,carry} <= 0;
            {previous,publish,pending,second,round_no,step,digit,column,sweep} <= 0;
        end else case (phase)
            Scrub: begin
                if (!live) begin acc <= 0; pending <= 0; publish <= 0; end
                if (sweep == 111) begin
                    sweep <= 0;
                    if (pending && live) phase <= Result;
                    else phase <= Idle;
                end else sweep <= sweep+1'b1;
            end
            Idle: if (start && live) begin
                publish <= public_op;
                k <= {1'b1,scalar[253:3],3'b0};
                acc <= public_op ? 255'd9 : peer[254:0];
                round_no <= 254;
                phase <= Init;
            end
            Init: begin
                if (digit >= 2) acc <= {acc[16:0],acc[254:17]};
                if (column == 14) begin
                    column <= 0;
                    if (digit == 3) begin phase <= Swap; digit <= 0; end
                    else digit <= digit+1'b1;
                end else column <= column+1'b1;
            end
            Swap: begin
                saved <= swap_pair ? l : r;
                phase <= SwapNext;
            end
            SwapNext: begin
                saved <= 0;
                phase <= Swap;
                if (column == 14) begin
                    column <= 0; second <= !second;
                    if (second) begin
                        previous <= k[254];
                        k <= {k[253:0],1'b0};
                        phase <= Dispatch;
                    end
                end else column <= column+1'b1;
            end
            Dispatch: begin
                if (op == Mul) phase <= Column;
                else phase <= Linear;
            end
            Column: begin
                if (digit >= 2) begin
                    if (digit > {1'b0,column}+5'd2) high <= high + {4'b0,product};
                    else low <= low + {4'b0,product};
                end
                if (digit == 16) begin digit <= 0; phase <= Combine; end
                else digit <= digit+1'b1;
            end
            Combine: begin
                total <= weighted + {5'b0,low} + {12'b0,carry};
                low <= 0; high <= 0;
                phase <= Emit;
            end
            Emit, Linear: begin
                acc <= {phase == Emit ? total[16:0] : linear_sum[16:0],acc[254:17]};
                carry <= phase == Emit ? {5'b0,total[42:17]} : {28'b0,linear_sum[19:17]};
                total <= 0;
                if (column == 14) begin column <= 0; phase <= Wrap; end
                else begin
                    column <= column+1'b1;
                    if (phase == Emit) phase <= Column;
                end
            end
            // Two fixed carry sweeps followed by a trial subtraction of p.
            Wrap: begin
                carry <= (carry << 4) + (carry << 1) + carry;
                phase <= Normalize;
            end
            Normalize: begin
                acc <= {folded[16:0],acc[254:17]};
                carry <= {16'b0,folded[31:17]};
                if (column == 14) begin
                    column <= 0; second <= !second;
                    if (second) phase <= Trial;
                    else phase <= Wrap;
                end else column <= column+1'b1;
            end
            Trial: begin
                acc <= {acc[16:0],acc[254:17]};
                trial <= {test_sum[16:0],trial[254:17]};
                carry <= {30'b0,test_sum[17]};
                if (column == 14) begin column <= 0; phase <= Store; end
                else column <= column+1'b1;
            end
            Store: begin
                acc <= {canonical,acc[254:17]};
                trial <= {17'b0,trial[254:17]};
                if (column == 14) begin
                    column <= 0; carry <= 0;
                    step <= step+1'b1;
                    phase <= Dispatch;
                    if (step == 17 && round_no != 0) begin
                        round_no <= round_no-1'b1;
                        step <= 0; phase <= Swap;
                    end else if (step == 17) round_no <= 254;
                    else if (step == 19 && round_no != 0) begin
                        round_no <= round_no-1'b1;
                        step <= 18;
                    end else if (step == 20) begin
                        step <= 0; pending <= 1;
                        {k,trial,saved,low,high,total,previous} <= 0;
                        phase <= Scrub;
                    end
                end else column <= column+1'b1;
            end
            default: begin
                phase <= Scrub;
                {k,acc,trial,saved,low,high,total,carry} <= 0;
                {previous,publish,pending,second,round_no,step,digit,column,sweep} <= 0;
            end
        endcase
    end
`ifdef FORMAL
    // Track an arbitrary physical word, including the stride padding.
    (* anyconst *) logic [6:0] watched;
    logic past_valid = 0;
    always @(posedge clk) begin
        past_valid <= 1;
        assume(watched < 112);
        if (!past_valid) assume(!rst_n);
        else begin
            assert(sweep <= 111 && (phase == Scrub || sweep == 0));
            if (phase == Idle || phase == Result || (phase == Scrub && watched < sweep))
                assert(bank[watched] == 0);
            if (!live || phase == Scrub)
                assert({ready,done,error,public_key,shared} == 0);
            if (phase == Scrub || phase == Idle)
                assert({k,trial,saved,low,high,total,carry,lq,rq,product} == 0);
            if (phase == Scrub && !pending) assert(acc == 0);
            if (phase == Idle) assert({acc,pending} == 0);
            if (!$past(live)) begin
                assert(phase == Scrub || phase == Idle);
                assert({k,acc,trial,saved,low,high,total,carry,lq,rq,product,pending} == 0);
            end
            if ($past(phase == Scrub && rst_n && sweep < 111))
                assert(phase == Scrub && sweep == $past(sweep)+1'b1);
        end
    end
`endif
endmodule
`default_nettype wire
