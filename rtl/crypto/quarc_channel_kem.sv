// SPDX-License-Identifier: CERN-OHL-P-2.0
// Volatile private service. Generate once per exchange, then decapsulate once.
`timescale 1ns/1ps
`default_nettype none
module quarc_channel_kem (
    output wire kem_clean,
    input wire clk, por_n, kem_enable,
    input wire entropy_valid, entropy_fail,
    input wire [31:0] entropy_word,
    output wire entropy_ready,
    output wire kem_pk_valid, kem_ct_ready, kem_result, kem_fault,
    output wire [31:0] kem_pk_word,
    output wire [255:0] share0, share1,
    input wire kem_pk_ready, kem_ct_valid,
    input wire [31:0] kem_ct_word
);
    typedef enum logic [3:0] {Boot, Generate, KeyWait, ReadKey, Capture, SendKey,
        Receive, Decap, ResultWait, Complete, Failed} phase_t;
    phase_t phase;
    logic [8:0] index;
    logic [31:0] word_q;
    wire idle, slot_valid, session_valid, bus_ack;
    wire [31:0] bus_rdata;
    wire [255:0] session0, session1;
    wire live = kem_enable && !entropy_fail;
    // Pulse reset on either boundary, then keep clocking the private RAM sweep.
    logic running;
    always_ff @(posedge clk) running <= por_n && live;
    // running falls on the reset edge. Idle returns only after BootClean.
    assign kem_clean = por_n && !live && !running && idle && !slot_valid && !session_valid;
    assign kem_pk_valid = live && phase == SendKey;
    assign kem_pk_word = kem_pk_valid ? word_q : 0;
    assign kem_ct_ready = live && phase == Receive;
    assign kem_result = live && phase == Complete && session_valid;
    assign kem_fault = kem_enable && (entropy_fail || phase == Failed);
    assign share0 = kem_result ? session0 : 0;
    assign share1 = kem_result ? session1 : 0;
    wire write_ct = kem_ct_valid && kem_ct_ready;
    kem_private kem (
        .clk, .rst_n(por_n && running == live), .command_allowed(live), .idle, .slot_valid, .commit(),
        .bus_req(phase == Generate || phase == Decap || phase == ReadKey || write_ct),
        .bus_we(phase != ReadKey), .bus_be(4'hf),
        .bus_addr(write_ct ? 8'd32 : phase == ReadKey ? 8'd36 : 8'd0),
        .bus_wdata(write_ct ? kem_ct_word : phase == Generate ? 32'd18 : 32'd17),
        .bus_rdata, .bus_ack, .irq_done(), .irq_error(),
        .entropy_valid, .entropy_fail, .entropy_word, .entropy_ready,
        .session_valid, .session0, .session1
    );
    always_ff @(posedge clk) begin
        if (!live || !running) begin phase <= Boot; index <= 0; word_q <= 0; end
        else case (phase)
            Boot: if (idle) phase <= Generate;
            Generate: phase <= KeyWait;
            KeyWait: if (idle) begin
                if (slot_valid) phase <= ReadKey;
                else phase <= Failed;
            end
            ReadKey: phase <= Capture;
            Capture: begin
                if (bus_ack) begin word_q <= bus_rdata; phase <= SendKey; end
                else phase <= Failed;
            end
            SendKey: if (kem_pk_ready) begin
                if (index == 295) begin phase <= Receive; index <= 0; end
                else begin phase <= ReadKey; index <= index+1'b1; end
            end
            Receive: if (write_ct) begin
                if (index == 271) phase <= Decap;
                else index <= index+1'b1;
            end
            Decap: phase <= ResultWait;
            ResultWait: if (idle) begin
                if (session_valid) phase <= Complete;
                else phase <= Failed;
            end
            Complete, Failed: ;
            default: phase <= Failed;
        endcase
    end

`ifdef FORMAL
    logic past_valid = 0;
    logic [9:0] transfers;
    always_ff @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!por_n);
        // The channel cannot enable the private engine under cold reset.
        if (!por_n) assume(!kem_enable);
        if (!live || !running) transfers <= 0;
        else if ((kem_pk_valid && kem_pk_ready) || write_ct)
            transfers <= transfers+1'b1;
        if (past_valid) begin
            case (phase)
                Boot, Generate, KeyWait: begin assert(transfers == 0 && index == 0); end
                ReadKey, Capture, SendKey: begin assert(index < 296 && transfers == index); end
                Receive: begin assert(index < 272 && transfers == 296 + index); end
                Decap, ResultWait, Complete: begin assert(transfers == 568); end
                default: ;
            endcase
            if (phase != Boot) assert(running);
            if (kem_result) assert(transfers == 568 && session_valid && live);
            else assert({share0,share1} == 0);
            if (!live) assert(!kem_pk_valid && !kem_ct_ready && !kem_result);
            if ($past(kem_pk_valid && !kem_pk_ready) && live)
                assert(kem_pk_valid && kem_pk_word == $past(kem_pk_word));
            if (phase == Complete && $past(phase != Complete))
                assert($past(phase == ResultWait && idle && session_valid));
        end
    end
`endif
endmodule
`default_nettype wire
