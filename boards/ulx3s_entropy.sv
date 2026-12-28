// SPDX-License-Identifier: CERN-OHL-P-2.0
// Standalone characterization image. Never connect this raw stream to
// a device with keys. No processor, Crypto service or host commands.
`timescale 1ns/1ps
`default_nettype none
module ulx3s_entropy (
    input wire clk_25mhz,
    output wire uart_tx,
    output wire [2:0] led
);
    wire clk = clk_25mhz;
    logic active = 0;
    wire noise;
    noise_source rings (.clk, .en(active), .noise);
    // Match the TRNG synchronizer and 64-clock sampling interval. Keep
    // startup, stuck and biased samples for offline assessment.
    logic [1:0] sync = 0;
    logic [5:0] divider = 0;
    wire sample_tick = &divider;
    logic [9:0] position = 0;
    logic [6:0] partial = 0;
    logic [7:0] data [0:255];
    logic bank = 0, overrun = 0;
    wire frame = sample_tick && (&position);

    logic sending = 0;
    logic [31:0] number = 0;
    logic [7:0] offset = 0, payload;
    logic [31:0] crc = '1;
    wire [31:0] status;
    logic polling = 0;
    wire send = sending && polling && !status[0] && !overrun;
    assign led = {overrun,number[7],active && !overrun};

    always_ff @(posedge clk) begin
        active <= 1;
        sync <= {sync[0],noise};
        if (active) divider <= divider + 1'b1;
        if (sample_tick) begin
            partial <= {partial[5:0],sync[1]};
            position <= position + 1'b1;
            if (&position[2:0]) data[{bank,position[9:3]}] <= {partial,sync[1]};
            if (frame) begin
                bank <= !bank;
                if (sending) overrun <= 1;
            end
        end
        payload <= data[{!bank,offset[6:0]-7'd8}];
    end

    // QEN1 | sequence LE32 | 1024 samples, oldest bit first | CRC32 LE.
    function automatic [31:0] update(input [31:0] prior, input [7:0] octet);
        logic [31:0] c;
        c = prior ^ {24'b0,octet};
        for (integer n=0;n<8;n++)
            c = (c >> 1) ^ (c[0] ? 32'hedb88320 : 32'b0);
        update = c;
    endfunction
    logic [7:0] octet;
    always_comb begin
        if (offset < 4) octet = "Q";
        else if (offset < 8) octet = number[offset[1:0]*8+:8];
        else if (offset < 136) octet = payload;
        else octet = ~crc[offset[1:0]*8+:8];
        case (offset)
            1: octet = "E";
            2: octet = "N";
            3: octet = "1";
            default: ;
        endcase
    end
    uart #(.CLK_FREQ(25000000), .BAUD_RATE(1000000)) tx (
        .clk, .rst_n(active), .bus_req(1'b1), .bus_we(send),
        .bus_addr(send ? 8'h00 : 8'h04), .bus_wdata({24'b0,octet}),
        .bus_rdata(status), .bus_ack(), .uart_tx, .uart_rx(1'b1), .irq_rx()
    );
    always_ff @(posedge clk) begin
        polling <= active && !send;
        if (frame && !sending) begin
            sending <= 1;
            offset <= 0;
            crc <= '1;
        end else if (send) begin
            if (offset < 136) crc <= update(crc,octet);
            offset <= offset + 1'b1;
            if (offset == 139) begin
                number <= number + 1'b1;
                sending <= 0;
            end
        end
    end
endmodule
`default_nettype wire
