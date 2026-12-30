// SPDX-License-Identifier: CERN-OHL-P-2.0
// Isolated lab fixture. Public KEM loopback and optional internal signing self-test.
// The synthetic platform grant and lifecycle authority are for this image only.
`default_nettype none
`timescale 1ns/1ps
module ulx3s_crypto (
`ifdef QUARC_CRYPTO_FRAM
    output wire fram_cs_n, fram_sck, fram_mosi,
    input wire fram_miso,
`endif
    input wire clk_25mhz,
    output wire [2:0] led
);
`ifdef QUARC_CRYPTO_SIGN
    localparam integer StateBits = 5, TimerBits = 26;
`else
    localparam integer StateBits = 4, TimerBits = 24;
`endif
    typedef enum logic [StateBits-1:0] {
`ifdef QUARC_CRYPTO_SIGN
        Lock, Generate, Request, Message, Drain, Wipe,
`endif
        Startup, Poll, Arm, Submit, WaitIrq, Check, Download, Clear,
        Transition, Fetch, Upload, Passed, Failed, WarmReset
    } state_t;
    typedef enum logic [1:0] {KeyGen, Encap, Decap} job_t;
    state_t state = Startup;
    job_t job = KeyGen;
    logic [TimerBits-1:0] elapsed = 0;
    logic [8:0] index = 0;
    logic [31:0] words [0:295];
    logic [31:0] word_q;
    logic enable = 0;
    logic select_bus, write_bus;
    logic [7:0] addr;
    logic [31:0] data;
    wire ready, err, irq, timeout_fault;
    wire [31:0] result;
`ifdef QUARC_CRYPTO_RETAIN
    wire storage_fault;
`else
    wire storage_fault = 0;
`endif
    wire running = state != Passed && state != Failed;
    wire grant = running && state != Startup;
`ifdef QUARC_CRYPTO_FRAM
    // Withdrawal starts the media sweep. Delay the pass indication until
    // both encrypted banks and the volatile controller acknowledge it.
    wire fram_clean;
    wire pass = state == Passed && fram_clean;
    wire fail = state == Failed || (state == Passed && storage_fault);
    assign led = {fail, pass, !fail && !pass};
`else
    assign led = {state == Failed, state == Passed, running};
`endif

`ifdef QUARC_CRYPTO_SIGN
    wire sign_ready, sign_valid, sign_last, sign_wiped, sign_fault;
`ifdef QUARC_SIGN_AUTH
    // Public, fixed test vector. Never use this nonce for a host service.
    localparam logic [191:0] Nonce = 192'h000102030405060708090a0b0c0d0e0f1011121314151617;
    logic [255:0] anchor [0:0];
    logic [7:0] proof [0:5260];
    logic [7:0] proof_q;
    logic [12:0] count = 0;
    wire [255:0] challenge;
    wire [7:0] response;
    wire lc_done, lc_error, proof_ready, sign_done;
    wire sign_access = state == Request || state == Message || state == Drain || state == Wipe;
    wire proof_step = state == Message && proof_ready;
    initial begin
        $readmemh("build/ulx3s-anchor.mem", anchor);
        $readmemh("build/ulx3s-proof.mem", proof);
    end
    // Prefetch byte zero while waiting for the grant. Hold through stalls.
    always_ff @(posedge clk_25mhz)
        if (state == Request || (proof_step && count != 5260))
            proof_q <= proof[state == Request ? 13'd0 : count + 1'b1];
`else
    wire gen_ready, msg_ready;
    logic [11:0] count = 0;
`endif
    wire transition = state == Transition || state == Lock;
    wire [1:0] target = state == Lock ? 2'd2 : 2'd1;
    localparam state_t AfterKem = Lock;
`else
    wire transition = state == Transition;
    wire [1:0] target = 2'd1;
    wire sign_fault = 0;
    localparam state_t AfterKem = Passed;
`endif

    quarc_top #(.IBEX_REGFILE(1)) soc (
        .clk_25mhz(clk_25mhz), .uart_rx(1'b1), .uart_tx(), .spi_sck(1'b0),
        .spi_mosi(1'b0), .spi_miso(), .spi_cs_n(1'b1), .led(),
`ifdef QUARC_CRYPTO_RETAIN
`ifdef QUARC_CRYPTO_FRAM
        .fram_cs_n, .fram_sck, .fram_mosi, .fram_miso, .fram_clean,
`endif
        .storage_fault,
        .warm_reset_i(state == WarmReset),
`endif
`ifdef QUARC_CRYPTO_SIGN
`ifdef QUARC_SIGN_AUTH
        .lc_done, .lc_error, .sign_sealed(1'b1), .sign_revoke(1'b0),
        .sign_owner(32'd7), .sign_anchor(anchor[0]), .sign_nonce(Nonce),
        .sign_access, .sign_challenge(challenge), .sign_request(state == Request),
        .sign_payload(128'h000102030405060708090a0b0c0d0e0f),
        .sign_proof(proof_q), .sign_proof_valid(state == Message),
        .sign_proof_last(count == 5260), .sign_proof_ready(proof_ready),
        .sign_ready, .sign_done, .sign_fault, .sign_wiped,
        .sign_accept(state == Drain), .sign_byte(response), .sign_valid, .sign_last,
`else
        .sign_access(grant), .sign_generate_grant(grant), .sign_grant(grant),
        .sign_owner(32'd1), .sign_wipe(state == Wipe),
        .sign_generate(state == Generate), .sign_generate_ready(gen_ready),
        .sign_request(state == Request), .sign_ready, .sign_key_valid(),
        .sign_pk_addr(11'd0), .sign_pk_byte(), .sign_fault, .sign_timeout(), .sign_wiped,
        .sign_length(32'd16), .sign_message(count[7:0]), .sign_message_last(count == 15),
        .sign_message_valid(state == Message), .sign_message_ready(msg_ready),
        .sign_accept(state == Drain), .sign_byte(), .sign_valid, .sign_last,
`endif
`endif
        .access_i(grant), .abort_i(1'b0), .slot_mask(8'h03),
        .timeout_o(timeout_fault), .lc_transition(transition),
        .lc_authorized(1'b1), .lc_root_valid(1'b1), .lc_target(target),
        .psel(select_bus), .penable(enable), .pwrite(write_bus), .paddr(addr),
        .pprot(3'b001), .pstrb(write_bus ? 4'hf : 4'h0), .pwdata(data),
        .pready(ready), .pslverr(err), .irq(irq), .prdata(result)
    );

    always_comb begin
        select_bus = 1;
        write_bus = 1;
        addr = 0;
        data = 0;
        case (state)
            Poll, Check: begin addr = 4; write_bus = 0; end
            Arm: begin addr = 8; data = 1; end
            Submit: data = job == KeyGen ? 32'h12 : job == Encap ? 5 : 32'h11;
            Download: begin addr = 20; write_bus = 0; end
            Clear: begin addr = 12; data = 1; end
            Upload: begin addr = 16; data = word_q; end
            default: select_bus = 0;
        endcase
    end

    // Reuse the public key buffer for the ciphertext after encapsulation.
    wire accepted = enable && ready && !err;
    always_ff @(posedge clk_25mhz) begin
        if (state == Download && accepted) words[index] <= result;
        if (state == Fetch) word_q <= words[index];
    end

    always_ff @(posedge clk_25mhz) begin
        if (running) elapsed <= elapsed + 1'b1;
        if (&elapsed || (grant && (timeout_fault || storage_fault || sign_fault))) begin
            state <= Failed;
            enable <= 0;
        end else if (select_bus) begin
            // Hold the setup payload stable through all APB wait states.
            if (!enable) enable <= 1;
            else if (ready) begin
                enable <= 0;
                // The service rejects status reads during measured boot
                // and the lifecycle update. Retry only in those windows.
                if (err) begin
                    if (state != Poll) state <= Failed;
                end else case (state)
                    Poll: if (result == 1) state <= Arm;
                    Arm: state <= job == KeyGen ? Submit : Fetch;
                    Submit: state <= WaitIrq;
                    Check: begin
                        if (job == Decap) state <= result == 2 ? Clear : Failed;
                        else if (result == (job == KeyGen ? 32'h0128_000a : 32'h0110_000a))
                            state <= Download;
                        else state <= Failed;
                    end
                    Download: begin
                        if (index == (job == KeyGen ? 295 : 271)) begin
                            index <= 0;
                            state <= Clear;
                        end else index <= index + 1'b1;
                    end
                    Clear: case (job)
                        KeyGen: begin job <= Encap; state <= Transition; end
`ifdef QUARC_CRYPTO_RETAIN
                        Encap: begin job <= Decap; state <= WarmReset; end
`else
                        Encap: begin job <= Decap; state <= Fetch; end
`endif
                        Decap: state <= AfterKem;
                        default: state <= Failed;
                    endcase
                    Upload: begin
                        if (index == (job == Encap ? 295 : 271)) begin
                            index <= 0;
                            state <= Submit;
                        end else begin
                            index <= index + 1'b1;
                            state <= Fetch;
                        end
                    end
                    default: state <= Failed;
                endcase
            end
        end else case (state)
            Startup: if (elapsed == 63) state <= Poll;
            WaitIrq: if (irq) state <= Check;
            Transition, WarmReset: state <= Poll;
            Fetch: state <= Upload;
`ifdef QUARC_CRYPTO_SIGN
`ifdef QUARC_SIGN_AUTH
            Lock: state <= Generate;
            Generate: begin
                if (lc_error) state <= Failed;
                else if (lc_done) state <= Request;
            end
            Request: if (sign_ready)
                state <= challenge == {Nonce,64'd1} ? Message : Failed;
            Message: if (proof_step) begin
                if (count == 5260) begin count <= 0; state <= Drain; end
                else count <= count + 1'b1;
            end
            Drain: if (sign_valid) begin
                if (sign_last != (count == 5260)) state <= Failed;
                else if (sign_last) state <= Wipe;
                else count <= count + 1'b1;
            end
            Wipe: if (sign_done && sign_wiped) state <= Passed;
`else
            // Lock after the KEM session check. The managed service verifies
            // the signature internally before the first byte can be drained.
            Lock: state <= Generate;
            Generate: if (gen_ready) state <= Request;
            Request: if (sign_ready) state <= Message;
            Message: if (msg_ready) begin
                count <= count + 1'b1;
                if (count == 15) begin count <= 0; state <= Drain; end
            end
            Drain: if (sign_valid) begin
                if (sign_last != (count == 3308)) state <= Failed;
                else if (sign_last) state <= Wipe;
                else count <= count + 1'b1;
            end
            Wipe: if (sign_wiped) state <= Passed;
`endif
`endif
            Passed, Failed: ;
            default: state <= Failed;
        endcase
    end
endmodule
`default_nettype wire
