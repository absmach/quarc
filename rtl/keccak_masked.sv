// keccak_masked.sv - compact Keccak-f[1600] with first-order Boolean masking
//
// The state is held as two shares; their XOR is the real state. Shares only
// meet in the DOM multipliers (keccak_dom_and), where every cross-share product
// is blinded with a fresh random bit and registered before it is used.
//
// One 64-bit lane is processed per cycle, 76 cycles per round, 1,824 cycles per
// permutation without randomness stalls:
//   theta  25 cycles  column parities into a ring of five lanes
//   row    5 x 10     load five lanes (theta, rho, pi), then chi and iota
//   gap    1          lets the last write land before the next round reads
//
// The state is updated in place. Lane (x,y) of round r is stored at (x, y')
// with y' = a*x + b*y mod 5, where (a,b) cycles through (0,1) (1,2) (3,4) (2,3).
// The mapping repeats every 4 rounds, so it is the identity before and after a
// permutation. Host lane index is x + 5*y, as in keccak.v.

`default_nettype none
`timescale 1ns/1ps

// Domain-oriented masked AND: q0 ^ q1 = (a0 ^ a1) & (b0 ^ b1), one cycle later
`ifndef KEM_FLATTEN_PROOF
(* keep_hierarchy *)
`endif
module keccak_dom_and #(
    parameter int W = 64
) (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          en,
    input  wire  [W-1:0] a0, a1,
    input  wire  [W-1:0] b0, b1,
    input  wire  [W-1:0] r,      // fresh, uniform, never reused
    output logic [W-1:0] q0, q1
);
    (* keep *) logic [W-1:0] p00, p01, p10, p11;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            p00 <= '0;
            p01 <= '0;
            p10 <= '0;
            p11 <= '0;
        end else if (en) begin
            p00 <= a0 & b0;
            p01 <= (a0 & b1) ^ r;
            p10 <= (a1 & b0) ^ r;
            p11 <= a1 & b1;
        end
    end

    assign q0 = p00 ^ p01;
    assign q1 = p11 ^ p10;
endmodule

// Everything one share needs: state memory, parity ring, row ring, rotator.
// Two copies are used, and no signal of one share enters the other's copy.
`ifndef KEM_FLATTEN_PROOF
(* keep_hierarchy *)
`endif
module keccak_share (
    input  wire         clk,
    input  wire         rst_n,
    // State memory, one read and one write port
    input  wire  [4:0]  raddr,
    input  wire  [4:0]  waddr,
    input  wire  [1:0]  we,          // per 32-bit half
    input  wire         host,        // write host data instead of chi output
    input  wire         host_xor,
    input  wire  [31:0] host_wdata,
    output logic [63:0] rdata,
    // Datapath control
    input  wire         par_clr,
    input  wire         par_acc,     // accumulate rdata into the parity ring
    input  wire         par_rot,     // rotate the parity ring
    input  wire         row_load,    // shift theta/rho output into the row ring
    input  wire         row_rot,     // rotate the row ring
    input  wire  [5:0]  rho,
    input  wire  [63:0] iota,        // zero for share 1
    // Chi
    output logic [63:0] b1, b2,
    input  wire  [63:0] q
);
    logic [63:0]      mem [0:31];
    logic [4:0][63:0] par;           // par[0] belongs to the lane being read
    logic [4:0][63:0] row;
    logic [63:0]      wdata, theta, rot;

    assign rdata = mem[raddr];
    assign wdata = host ? ({2{host_wdata}} ^ (host_xor ? rdata : 64'h0))
                        : (row[4] ^ q ^ iota);

    always_ff @(posedge clk) begin
        if (we[0]) mem[waddr][31:0]  <= wdata[31:0];
        if (we[1]) mem[waddr][63:32] <= wdata[63:32];
    end

    // theta: D[x] = C[x-1] ^ rotl(C[x+1], 1)
    assign theta = rdata ^ par[4] ^ {par[1][62:0], par[1][63]};

    // rho: left rotation
    always_comb begin
        rot = theta;
        for (int i = 0; i < 6; i++)
            if (rho[i]) rot = (rot << (1 << i)) | (rot >> (64 - (1 << i)));
    end

    always_ff @(posedge clk) begin
        if (!rst_n || par_clr)
            par <= '0;
        else if (par_acc)
            par <= {par[0] ^ rdata, par[4:1]};
        else if (par_rot)
            par <= {par[0], par[4:1]};
    end

    always_ff @(posedge clk) begin
        if (!rst_n)
            row <= '0;
        else if (row_load)
            row <= {rot, row[4:1]};
        else if (row_rot)
            row <= {row[0], row[4:1]};
    end

    assign b1 = row[1];
    assign b2 = row[2];
endmodule

module keccak_masked (
    input  wire         clk,
    input  wire         rst_n,

    input  wire         start,       // pulse while !busy
    output logic        busy,
    output logic        done,        // pulse, state is readable from this cycle

    // Host access, ignored while busy. s_addr = {lane 0..24, high word}
    input  wire         s_we,
    input  wire         s_xor,       // XOR into the state instead of replacing
    input  wire  [5:0]  s_addr,
    input  wire  [31:0] s_wdata0,
    input  wire  [31:0] s_wdata1,
    output logic [31:0] s_rdata0,    // zero while busy
    output logic [31:0] s_rdata1,

    // Fresh randomness: 64 bits are used in every cycle with valid && ready
    input  wire         rnd_valid,
    output logic        rnd_ready,
    input  wire  [63:0] rnd
);
    typedef enum logic [2:0] {IDLE, THETA, LOAD, CHI, GAP} state_e;
    state_e     st;
    logic [4:0] round;
    logic [2:0] x, y;                // x: step within five, y: row
    logic       wb;                  // chi output is written this cycle
    logic [4:0] wb_addr;
    logic       wb_iota;

    // Evaluate the physical lane mapping at elaboration. The four layouts
    // repeat every four rounds and depend only on public coordinates.
    function automatic logic [4:0] loc(input integer r, lx, ly);
        integer py;
        case (r % 4)
            0:       py = ly;
            1:       py = lx + 2*ly;
            2:       py = 3*lx + 4*ly;
            default: py = 2*lx + 3*ly;
        endcase
        return 5'(lx + 5*(py % 5));
    endfunction

    function automatic logic [5:0] rho_offset(input logic [2:0] lx, ly);
        case ({ly, lx})
            {3'd0, 3'd1}: return 6'd1;
            {3'd0, 3'd2}: return 6'd62;
            {3'd0, 3'd3}: return 6'd28;
            {3'd0, 3'd4}: return 6'd27;
            {3'd1, 3'd0}: return 6'd36;
            {3'd1, 3'd1}: return 6'd44;
            {3'd1, 3'd2}: return 6'd6;
            {3'd1, 3'd3}: return 6'd55;
            {3'd1, 3'd4}: return 6'd20;
            {3'd2, 3'd0}: return 6'd3;
            {3'd2, 3'd1}: return 6'd10;
            {3'd2, 3'd2}: return 6'd43;
            {3'd2, 3'd3}: return 6'd25;
            {3'd2, 3'd4}: return 6'd39;
            {3'd3, 3'd0}: return 6'd41;
            {3'd3, 3'd1}: return 6'd45;
            {3'd3, 3'd2}: return 6'd15;
            {3'd3, 3'd3}: return 6'd21;
            {3'd3, 3'd4}: return 6'd8;
            {3'd4, 3'd0}: return 6'd18;
            {3'd4, 3'd1}: return 6'd2;
            {3'd4, 3'd2}: return 6'd61;
            {3'd4, 3'd3}: return 6'd56;
            {3'd4, 3'd4}: return 6'd14;
            default:      return 6'd0;
        endcase
    endfunction

    // Round constant bits 63, 31, 15, 7, 3, 1, 0; all others are zero
    function automatic logic [6:0] rc(input logic [4:0] r);
        case (r)
            5'd0:    return 7'b0000001;
            5'd1:    return 7'b0011010;
            5'd2:    return 7'b1011110;
            5'd3:    return 7'b1110000;
            5'd4:    return 7'b0011111;
            5'd5:    return 7'b0100001;
            5'd6:    return 7'b1111001;
            5'd7:    return 7'b1010101;
            5'd8:    return 7'b0001110;
            5'd9:    return 7'b0001100;
            5'd10:   return 7'b0110101;
            5'd11:   return 7'b0100110;
            5'd12:   return 7'b0111111;
            5'd13:   return 7'b1001111;
            5'd14:   return 7'b1011101;
            5'd15:   return 7'b1010011;
            5'd16:   return 7'b1010010;
            5'd17:   return 7'b1001000;
            5'd18:   return 7'b0010110;
            5'd19:   return 7'b1100110;
            5'd20:   return 7'b1111001;
            5'd21:   return 7'b1011000;
            5'd22:   return 7'b0100001;
            default: return 7'b1110100;
        endcase
    endfunction

    // Row y of the new state uses old lanes (x, x+2y) for x = 0..4. They land in
    // column x+2y, so the row ring starts at column 2y; chi does not care.
    // Predecode the complete public schedule. This keeps cascaded modular
    // arithmetic off the path through the share RAMs and barrel shifters.
    wire [14:0] addresses [0:255];
    wire [5:0] rotations [0:63];
    for (genvar ly=0; ly<8; ly++) begin : g_y
        for (genvar lx=0; lx<8; lx++) begin : g_x
            localparam integer Index = 8*ly + lx;
            localparam integer Source = (lx + 2*ly) % 5;
            assign rotations[Index] = rho_offset(3'(lx), 3'(Source));
            for (genvar r=0; r<4; r++) begin : g_layout
                assign addresses[64*r + Index] = (lx < 5 && ly < 5) ?
                    {loc(r,lx,ly),loc(r,lx,Source),loc(r+1,Source,ly)} : 15'b0;
            end
        end
    end
    wire [4:0] theta_addr, load_addr, chi_addr;
    assign {theta_addr,load_addr,chi_addr} = addresses[{round[1:0],y,x}];
    wire [5:0] rotation = rotations[{y,x}];
    logic        step, last_x;
    logic [6:0]  rc_bits;
    logic [63:0] iota;

    assign last_x  = (x == 3'd4);
    assign step    = (st == CHI) && rnd_valid;
    assign rc_bits = rc(round);
    assign iota    = wb_iota ? {rc_bits[6], 31'b0, rc_bits[5], 15'b0, rc_bits[4], 7'b0,
                                rc_bits[3], 3'b0, rc_bits[2], 1'b0, rc_bits[1:0]} : 64'h0;

    assign busy      = (st != IDLE);
    assign rnd_ready = (st == CHI);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            st      <= IDLE;
            round   <= '0;
            x       <= '0;
            y       <= '0;
            wb      <= 1'b0;
            wb_addr <= '0;
            wb_iota <= 1'b0;
            done    <= 1'b0;
        end else begin
            done    <= 1'b0;
            wb      <= step;
            wb_addr <= chi_addr;
            wb_iota <= step && (x == 3'd0) && (y == 3'd0);

            if (st == THETA || st == LOAD || step)
                x <= last_x ? 3'd0 : x + 3'd1;

            case (st)
                IDLE: if (start) begin
                    st    <= THETA;
                    round <= '0;
                    x     <= '0;
                    y     <= '0;
                end
                THETA: if (last_x) begin
                    y <= (y == 3'd4) ? 3'd0 : y + 3'd1;
                    if (y == 3'd4) st <= LOAD;
                end
                LOAD: if (last_x) st <= CHI;
                CHI: if (step && last_x) begin
                    y  <= (y == 3'd4) ? 3'd0 : y + 3'd1;
                    st <= (y == 3'd4) ? GAP : LOAD;
                end
                default: begin       // GAP
                    round <= round + 5'd1;
                    st    <= THETA;
                    if (round == 5'd23) begin
                        st    <= IDLE;
                        round <= '0;
                        done  <= 1'b1;
                    end
                end
            endcase
        end
    end

    // Memory ports
    logic [4:0] raddr, waddr;
    logic [1:0] we;
    always_comb begin
        case (st)
            THETA:   raddr = theta_addr;
            LOAD:    raddr = load_addr;
            default: raddr = s_addr[5:1];
        endcase
        waddr = busy ? wb_addr : s_addr[5:1];
        we    = busy ? {2{wb}} : ({s_addr[0], ~s_addr[0]} & {2{s_we}});
    end

    logic [63:0] rd0, rd1, b1_0, b2_0, b1_1, b2_1, q0, q1;

    keccak_share u_share0 (
        .clk(clk), .rst_n(rst_n),
        .raddr(raddr), .waddr(waddr), .we(we),
        .host(!busy), .host_xor(s_xor), .host_wdata(s_wdata0), .rdata(rd0),
        .par_clr(st == IDLE || st == GAP), .par_acc(st == THETA), .par_rot(st == LOAD),
        .row_load(st == LOAD), .row_rot(step), .rho(rotation),
        .iota(iota), .b1(b1_0), .b2(b2_0), .q(q0)
    );
    keccak_share u_share1 (
        .clk(clk), .rst_n(rst_n),
        .raddr(raddr), .waddr(waddr), .we(we),
        .host(!busy), .host_xor(s_xor), .host_wdata(s_wdata1), .rdata(rd1),
        .par_clr(st == IDLE || st == GAP), .par_acc(st == THETA), .par_rot(st == LOAD),
        .row_load(st == LOAD), .row_rot(step), .rho(rotation),
        .iota(64'h0), .b1(b1_1), .b2(b2_1), .q(q1)
    );

    // chi: a[x] = b[x] ^ (~b[x+1] & b[x+2]). Inverting one share inverts the value.
    keccak_dom_and #(.W(64)) u_and (
        .clk(clk), .rst_n(rst_n), .en(step),
        .a0(~b1_0), .a1(b1_1), .b0(b2_0), .b1(b2_1), .r(rnd), .q0(q0), .q1(q1)
    );

    assign s_rdata0 = busy ? 32'h0 : (s_addr[0] ? rd0[63:32] : rd0[31:0]);
    assign s_rdata1 = busy ? 32'h0 : (s_addr[0] ? rd1[63:32] : rd1[31:0]);
endmodule

`default_nettype wire
