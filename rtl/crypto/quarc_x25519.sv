// SPDX-License-Identifier: CERN-OHL-P-2.0
// RFC 7748 X25519. Byte zero of every private and public port is [7:0].
// Only public_key may leave the trusted boundary. Use shared only for a KDF.
`timescale 1ns/1ps
`default_nettype none
module quarc_x25519 (
    input wire clk, rst_n, grant, abort_op, start, public_op,
    // RFC 7748 discards the high peer bit and overrides five scalar bits.
    /* verilator lint_off UNUSEDSIGNAL */
    input wire [255:0] scalar, peer,
    /* verilator lint_on UNUSEDSIGNAL */
    output wire ready, done, error,
    output wire [255:0] public_key, shared
);
    typedef enum logic [2:0] {Idle, Decode, Swap, Load, Product, Fold, Store, Result} phase_t;
    typedef enum logic [1:0] {Add, Sub, Mul} op_t;
    typedef enum logic [2:0] {X, Z, U, W, A, B} dst_t;
    phase_t phase;
    op_t op;
    dst_t dst;
    logic [254:0] x,z,u,w,a,b,base,k;
    logic [254:0] lhs, rhs;
    logic [256:0] acc;
    logic [7:0] round_no, digit;
    logic [4:0] step;
    logic previous, publish;
    wire live = rst_n && grant && !abort_op;
    assign ready = live && phase == Idle;
    wire ending = live && phase == Result;
    assign done = ending && |x;
    assign error = ending && !(|x);
    assign public_key = done && publish ? {1'b0,x} : 0;
    assign shared = done && !publish ? {1'b0,x} : 0;

    // Fixed register allocation for (X2,Z2), (X3,Z3) and two temporaries.
    // The last scalar bit is clamped to zero, so the final swap is a no-op.
    always_comb begin
        op = Mul;
        case (step)
            0:  begin dst=A; lhs=x; rhs=z; op=Add; end
            1:  begin dst=B; lhs=x; rhs=z; op=Sub; end
            2:  begin dst=X; lhs=u; rhs=w; op=Add; end
            3:  begin dst=Z; lhs=u; rhs=w; op=Sub; end
            4:  begin dst=Z; lhs=z; rhs=a; end
            5:  begin dst=X; lhs=x; rhs=b; end
            6:  begin dst=U; lhs=z; rhs=x; op=Add; end
            7:  begin dst=W; lhs=z; rhs=x; op=Sub; end
            8:  begin dst=U; lhs=u; rhs=u; end
            9:  begin dst=W; lhs=w; rhs=w; end
            10: begin dst=W; lhs=w; rhs=base; end
            11: begin dst=A; lhs=a; rhs=a; end
            12: begin dst=B; lhs=b; rhs=b; end
            13: begin dst=X; lhs=a; rhs=b; end
            14: begin dst=Z; lhs=a; rhs=b; op=Sub; end
            15: begin dst=B; lhs=z; rhs=255'd121665; end
            16: begin dst=B; lhs=a; rhs=b; op=Add; end
            17: begin dst=Z; lhs=z; rhs=b; end
            // Square and multiply by the fixed exponent p-2 = 2^255-21.
            18: begin dst=A; lhs=a; rhs=a; end
            19: begin dst=A; lhs=a; rhs=(round_no==4 || round_no==2) ? 255'd1 : z; end
            default: begin dst=X; lhs=x; rhs=a; end
        endcase
    end

    // Horner product, MSB first. Fold the high bits of 2*acc using
    // 2^255 = 19 mod p. The transient sum fits in 257 bits.
    wire [7:0] carry = 8'd19 * acc[256:254];
    wire [256:0] product = {2'b0,acc[253:0],1'b0} +
                           {2'b0,(rhs & {255{lhs[digit]}})} + {249'b0,carry};
    // After Fold the result is below 2^255+38. One correction suffices.
    wire [255:0] plus19 = {1'b0,acc[254:0]} + 256'd19;
    wire [254:0] canonical = acc[255] || plus19[255] ? plus19[254:0] : acc[254:0];
    localparam logic [254:0] P = {255{1'b1}} - 255'd18;

    always_ff @(posedge clk) begin
        if (!live || phase == Result || (phase == Idle && !start)) begin
            phase <= Idle;
            {x,z,u,w,a,b,base,k} <= 0;
            acc <= 0;
            previous <= 0;
            publish <= 0;
            step <= 0;
            round_no <= 0;
            digit <= 0;
        end else case (phase)
            Idle: begin
                publish <= public_op;
                k <= {1'b1,scalar[253:3],3'b0};
                acc <= public_op ? 257'd9 : {2'b0,peer[254:0]};
                phase <= Decode;
            end
            Decode: begin
                base <= canonical;
                u <= canonical;
                w <= 1;
                x <= 1;
                z <= 0;
                round_no <= 254;
                phase <= Swap;
            end
            Swap: begin
                if (previous != k[254]) begin
                    x <= u; z <= w;
                    u <= x; w <= z;
                end
                previous <= k[254];
                k <= {k[253:0],1'b0};
                step <= 0;
                phase <= Load;
            end
            Load: begin
                if (op == Mul) begin
                    acc <= 0;
                    digit <= 254;
                    phase <= Product;
                end else begin
                    if (op == Sub) acc <= {2'b0,lhs} + {2'b0,P} - {2'b0,rhs};
                    else acc <= {2'b0,lhs} + {2'b0,rhs};
                    phase <= Fold;
                end
            end
            Product: begin
                acc <= product;
                if (digit == 0) phase <= Fold;
                else digit <= digit - 1'b1;
            end
            Fold: begin
                acc <= {2'b0,acc[254:0]} + 257'd19 * acc[256:255];
                phase <= Store;
            end
            Store: begin
                case (dst)
                    X: x <= canonical;
                    Z: z <= canonical;
                    U: u <= canonical;
                    W: w <= canonical;
                    A: a <= canonical;
                    B: b <= canonical;
                    default: ;
                endcase
                phase <= Load;
                step <= step + 1'b1;
                if (step == 17) begin
                    if (round_no == 0) begin
                        a <= 1;
                        round_no <= 254;
                    end else begin
                        round_no <= round_no - 1'b1;
                        phase <= Swap;
                    end
                end else if (step == 19 && round_no != 0) begin
                    round_no <= round_no - 1'b1;
                    step <= 18;
                end else if (step == 20) phase <= Result;
            end
            default: phase <= Idle;
        endcase
    end
endmodule
`default_nettype wire
