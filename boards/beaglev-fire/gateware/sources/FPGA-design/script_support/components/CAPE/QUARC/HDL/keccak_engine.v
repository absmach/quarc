// keccak_engine.v - shared Keccak-f[1600] permutation engine
//
// One keccak_f1600 instance, arbitrated between two clients (client 0 has
// priority). The engine keeps no copy of the 1600-bit state, so clients must:
//   - pulse `req` for one cycle and hold `state_in` stable until `done`;
//   - sample `state_out` in the cycle `done` is high. It is shared by both
//     clients and is not valid at any other time.

`default_nettype none
`timescale 1ns/1ps

module keccak_engine (
    input  wire clk,
    input  wire rst_n,

    // client 0 (SHA-3)
    input  wire            c0_req,
    input  wire [1599:0]   c0_state_in,
    output wire            c0_done,
    output wire [1599:0]   c0_state_out,

    // client 1 (DRBG)
    input  wire            c1_req,
    input  wire [1599:0]   c1_state_in,
    output wire            c1_done,
    output wire [1599:0]   c1_state_out
);

    reg           busy;
    reg           active;        // client being permuted (0 or 1)
    reg           c0_pending;
    reg           c1_pending;

    wire          perm_done;
    wire [1599:0] perm_out;
    wire          perm_start = !busy && (c0_pending || c1_pending);
    wire          grant      = !c0_pending;      // client selected at start

    keccak_f1600 u_keccak (
        .clk      (clk),
        .rst_n    (rst_n),
        .start    (perm_start),
        .state_in (grant ? c1_state_in : c0_state_in),
        .state_out(perm_out),
        .done     (perm_done)
    );

    always @(posedge clk) begin
        if (!rst_n) begin
            busy       <= 1'b0;
            active     <= 1'b0;
            c0_pending <= 1'b0;
            c1_pending <= 1'b0;
        end else begin
            if (perm_start) begin
                busy   <= 1'b1;
                active <= grant;
                if (grant) c1_pending <= 1'b0;
                else       c0_pending <= 1'b0;
            end else if (perm_done) begin
                busy <= 1'b0;
            end

            // a new request wins over the clear above
            if (c0_req) c0_pending <= 1'b1;
            if (c1_req) c1_pending <= 1'b1;
        end
    end

    assign c0_done      = perm_done && busy && !active;
    assign c1_done      = perm_done && busy &&  active;
    assign c0_state_out = perm_out;
    assign c1_state_out = perm_out;

endmodule

`default_nettype wire
