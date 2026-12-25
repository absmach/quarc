// mask_prng.sv - randomness for masking: Trivium, 64 bits per cycle
//
// Write five 32-bit seed words (80-bit key, then 80-bit IV). After 18 warm-up
// cycles `valid` rises and a new word is available in every cycle; it is
// consumed with `ready`. Writing a seed word again starts a new seeding.
// Output before seeding is never marked valid.
//
// This only refreshes masks. Keys and nonces must come from the DRBG.

`default_nettype none
`timescale 1ns/1ps

module mask_prng (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         seed_we,
    input  wire  [31:0] seed,
    output logic        warming,
    output logic        valid,
    input  wire         ready,
    output logic [63:0] rnd
);
    localparam logic [4:0] WARMUP = 5'd18;   // 18 * 64 = 1,152 = 4 * 288 steps

    logic [288:1] s, s_next, n;              // numbered as in the Trivium paper
    logic         t1, t2, t3;
    logic [2:0]   words;
    logic [4:0]   warm;

    // Every tap is at least 66 stages from the start, so 64 steps fit in a cycle
    always_comb begin
        n   = s;
        rnd = '0;
        for (int i = 0; i < 64; i++) begin
            t1 = n[66]  ^ n[93];
            t2 = n[162] ^ n[177];
            t3 = n[243] ^ n[288];
            rnd[i] = t1 ^ t2 ^ t3;
            t1 = t1 ^ (n[91]  & n[92])  ^ n[171];
            t2 = t2 ^ (n[175] & n[176]) ^ n[264];
            t3 = t3 ^ (n[286] & n[287]) ^ n[69];
            n  = {n[287:178], t2, n[176:94], t1, n[92:1], t3};
        end
        s_next = n;
    end

    assign warming = (warm != 5'd0);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            s     <= '0;
            words <= '0;
            warm  <= '0;
            valid <= 1'b0;
        end else if (seed_we) begin
            valid <= 1'b0;
            warm  <= '0;
            words <= words + 3'd1;
            case (words)
                3'd0: begin
                    s          <= '0;
                    s[288:286] <= 3'b111;
                    s[32:1]    <= seed;
                end
                3'd1:    s[64:33]   <= seed;
                3'd2:    {s[109:94], s[80:65]} <= seed;
                3'd3:    s[141:110] <= seed;
                default: begin
                    s[173:142] <= seed;
                    words      <= '0;
                    warm       <= WARMUP;
                end
            endcase
        end else if (warming) begin
            s    <= s_next;
            warm <= warm - 5'd1;
            if (warm == 5'd1) valid <= 1'b1;
        end else if (valid && ready) begin
            s <= s_next;
        end
    end
endmodule

`default_nettype wire
