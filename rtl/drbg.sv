// SPDX-License-Identifier: CERN-OHL-P-2.0
// Standalone SHAKE256 compatibility generator. Not a production DRBG.
// RESEED: S = SHAKE256(S xor E, 32). GENERATE: SHAKE256(S, 32+n)
// supplies the new S in bytes 0..31 and the requested output thereafter.
// 20 control: 1 generate (length in 15:8), 2 reseed, 4 reset
// 24 status: ready, done, reseed needed, halted (low bit first)
// 28 consume output, 2c generation count, 34 append seed word.
`default_nettype none
`timescale 1ns/1ps
module drbg (
    input wire clk, rst_n,
    input wire bus_req, bus_we,
    input wire [7:0] bus_addr,
    input wire [31:0] bus_wdata,
    output logic [31:0] bus_rdata,
    output wire bus_ack, irq_done,
    output wire perm_req,
    output wire [1599:0] perm_state_in,
    input wire perm_done,
    input wire [1599:0] perm_state_out
);
    typedef enum logic [1:0] {Idle, Request, WaitResult, Drain} phase_t;
    phase_t phase;
    logic [255:0] drbg_state, entropy;
    logic [831:0] words;
    logic [3:0] seed_words;
    logic [7:0] remaining;
    logic [9:0] count;
    logic seeded, halted, done, reseeding;
    wire _unused = &{1'b0,perm_state_out[1599:1088]};
    wire ready = phase == Idle;
    wire need_seed = !seeded || count >= 1000;
    wire control = bus_req && bus_we && bus_addr == 8'h20;
    wire clear = control && bus_wdata == 4;
    wire [7:0] length = bus_wdata[15:8];
    wire generate_ok = bus_wdata == {16'b0,length,8'h01} &&
                       length != 0 && length <= 104 && !need_seed && !halted;
    wire reseed_ok = bus_wdata == 2 && seed_words == 8;
    assign bus_ack = bus_req;
    assign irq_done = done;
    assign perm_req = phase == Request && !clear && rst_n;
    // Keep the input stable until the shared permutation completes.
    wire [255:0] message = drbg_state ^ (reseeding ? entropy : 256'b0);
    assign perm_state_in = (phase == Request || phase == WaitResult) ?
        {512'b0,8'h80,816'b0,8'h1f,message} : '0;

    always_ff @(posedge clk) begin
        bus_rdata <= '0;
        if (!rst_n || clear) begin
            // A soft reset cannot cancel a request already in the arbiter.
            // Ignore its response before accepting another operation.
            if (rst_n && (phase == WaitResult || phase == Drain) && !perm_done)
                phase <= Drain;
            else phase <= Idle;
            drbg_state <= '0;
            entropy <= '0;
            words <= '0;
            seed_words <= '0;
            remaining <= '0;
            count <= '0;
            seeded <= 0;
            halted <= 0;
            done <= 0;
            reseeding <= 0;
        end else begin
            if (bus_req && !bus_we) begin
                case (bus_addr)
                    8'h24: bus_rdata <= {28'b0,halted,need_seed,done,ready};
                    8'h2c: bus_rdata <= {22'b0,count};
                    8'h28: if (ready && done && remaining != 0) begin
                        case (remaining)
                            1: bus_rdata <= {24'b0,words[7:0]};
                            2: bus_rdata <= {16'b0,words[15:0]};
                            3: bus_rdata <= {8'b0,words[23:0]};
                            default: bus_rdata <= words[31:0];
                        endcase
                        remaining <= remaining > 4 ? remaining - 4 : 0;
                        words <= remaining > 4 ? words >> 32 : '0;
                    end
                    default: ;
                endcase
            end
            case (phase)
                Idle: if (control) begin
                    done <= 0;
                    words <= '0;
                    remaining <= '0;
                    if (generate_ok || reseed_ok) begin
                        remaining <= generate_ok ? length : 0;
                        reseeding <= reseed_ok;
                        phase <= Request;
                    end else begin
                        halted <= 1;
                        seeded <= 0;
                        entropy <= '0;
                        seed_words <= '0;
                    end
                end else if (bus_req && bus_we && bus_addr == 8'h34) begin
                    if (seed_words < 8) begin
                        entropy <= {bus_wdata,entropy[255:32]};
                        seed_words <= seed_words + 1'b1;
                    end else begin
                        entropy <= '0;
                        seed_words <= '0;
                        halted <= 1;
                        seeded <= 0;
                        done <= 0;
                        words <= '0;
                        remaining <= '0;
                    end
                end
                Request: phase <= WaitResult;
                WaitResult: if (perm_done) begin
                    drbg_state <= perm_state_out[255:0];
                    if (reseeding) begin
                        entropy <= '0;
                        seed_words <= '0;
                        seeded <= 1;
                        halted <= 0;
                        count <= '0;
                    end else begin
                        words <= perm_state_out[1087:256];
                        count <= count + 1'b1;
                    end
                    done <= 1;
                    phase <= Idle;
                end
                Drain: if (perm_done) phase <= Idle;
            endcase
        end
    end
endmodule
`default_nettype wire
