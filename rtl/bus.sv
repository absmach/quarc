// bus.sv - Ibex instruction and data ports
// Boot ROM 0x0000_0000..0x0000_7fff is read/execute only.
// RAM 0x0001_4000..0x0001_bfff and MMIO are data only.
// Key slots have no CPU mapping. Unmapped requests return an access error.

// Bus protocol (Ibex memory interface):
//   * master asserts req (with addr/we/be/wdata)
//   * slave asserts gnt the same cycle, unless a SHA-3 access is pending
//   * slave asserts rvalid one cycle later (SHA-3: when it is ready), with
//     rdata for reads
//   * data_err follows the same timing as rvalid

`default_nettype none
`timescale 1ns/1ps

module quarc_bus #(
    parameter BOOT_ROM_FILE = "fw/boot.hex",
    parameter int CLK_FREQ  = 15_000_000,
    parameter bit Compact = 0,
    parameter bit OmitSlotZero = Compact
) (
    input  wire         clk,
    input  wire         rst_n,

`ifdef QUARC_CRYPTO
`ifdef QUARC_CRYPTO_RETAIN
`ifdef QUARC_CRYPTO_FRAM
    output wire fram_cs_n, fram_sck, fram_mosi, fram_clean,
    input wire fram_miso,
`endif
    output wire storage_fault,
    input wire retention_cold_n, retention_wipe,
`endif
`ifdef QUARC_CRYPTO_SIGN
    input wire sign_cold_n,
`ifdef QUARC_SIGN_AUTH
    // Protected configuration and grant. No CPU or APB mapping.
    input wire sign_platform_live,
    input wire sign_sealed, sign_revoke, sign_access,
    input wire [31:0] sign_owner,
    input wire [255:0] sign_anchor,
    input wire [191:0] sign_nonce,
    // Public one-shot request and response streams.
    output wire [255:0] sign_challenge,
    input wire sign_request,
    input wire [127:0] sign_payload,
    input wire [7:0] sign_proof,
    input wire sign_proof_valid, sign_proof_last,
    output wire sign_ready, sign_proof_ready, sign_done, sign_fault, sign_wiped,
`else
    // Trusted fabric client. Independent of the KEM APB mailbox.
    input wire sign_access, sign_generate_grant, sign_grant, sign_wipe,
    input wire [31:0] sign_owner,
    input wire sign_generate, sign_request,
    output wire sign_generate_ready, sign_ready, sign_key_valid,
    output wire sign_fault, sign_timeout, sign_wiped,
    input wire [10:0] sign_pk_addr,
    output wire [7:0] sign_pk_byte,
    input wire [31:0] sign_length,
    input wire [7:0] sign_message,
    input wire sign_message_valid, sign_message_last,
    output wire sign_message_ready,
`endif
    output wire [7:0] sign_byte,
    output wire sign_valid, sign_last,
    input wire sign_accept,
`endif
    output wire service_pending,
    input wire [7:0] slot_mask,
    input wire psel, penable, pwrite,
    input wire [7:0] paddr,
    input wire [2:0] pprot,
    input wire [3:0] pstrb,
    input wire [31:0] pwdata,
    output wire pready, pslverr, irq,
    output wire [31:0] prdata,
`elsif QUARC_SE_CRYPTO
    // Internal supervisor only. No connection to external host pins.
    input wire access_i, abort_i,
    output wire timeout_o,
    input wire [7:0] slot_mask,
    input wire psel, penable, pwrite,
    input wire [7:0] paddr,
    input wire [2:0] pprot,
    input wire [3:0] pstrb,
    input wire [31:0] pwdata,
    output wire pready, pslverr, irq,
    output wire [31:0] prdata,
`endif
    // A confirmed ROM can acknowledge startup, never supply a version.
    input wire [31:0] version_floor, image_version,
    input wire boot_confirmed,
    output wire boot_confirm,

`ifdef QUARC_SE_ADMISSION
`ifdef QUARC_SE_HOST
    input wire se_por_n, se_hold, se_cleanup_done,
    output wire se_ram_clean, se_ram_fault,
`endif
    output wire [1:0] se_lifecycle,
    output wire se_lc_fault, se_transition, se_wipe,
`endif
    // Trusted provisioning interface, separate from the CPU data bus.
    input wire policy_ready, policy_done,
    input wire [1:0] policy_state,
    output wire lc_advance,
    input wire lc_transition, lc_authorized, lc_root_valid,
    input wire [1:0] lc_target,
    output wire lc_done, lc_error,

    // Ibex instruction port
    input  wire         instr_req,
    input  wire  [31:0] instr_addr,
    output logic        instr_gnt,
    output logic        instr_rvalid,
    output logic [31:0] instr_rdata,
    output logic        instr_err,

    // Ibex data port
    input  wire         data_req,
    input  wire         data_we,
    input  wire  [3:0]  data_be,
    input  wire  [31:0] data_addr,
    input  wire  [31:0] data_wdata,
    output logic        data_gnt,
    output logic        data_rvalid,
    output logic [31:0] data_rdata,
    output logic        data_err,

    // Interrupts to Ibex
    output logic        irq_timer,
    output logic        irq_external,

    // Firmware watchdog expired. The top level resets the system.
    output logic        wdt_rst,

    // Pins
    output logic        uart_tx,
    input  wire         uart_rx,
    input  wire         spi_sck,
    input  wire         spi_mosi,
    output logic        spi_miso,
    input  wire         spi_cs_n,
    output logic [2:0]  led
);

    // ── Grant ────────────────────────────────────────────────────────────────
    // A SHA-3 request is accepted into a register and answered when the core is
    // ready; until then no other data request is granted. The grant must not
    // depend on the address, which arrives late in the cycle from the CPU adder.
    // Devices are selected with data_gnt, not data_req: a request that is still
    // waiting must not reach them.
    logic        lc_pending;
    logic        sha3_sel, sha3_gnt;
    logic         sha3_pend, sha3_we;
    logic  [7:0]  sha3_addr;
    logic  [31:0] sha3_wdata;
    assign instr_gnt = instr_req;
    assign data_gnt  = data_req && !sha3_pend && policy_ready && !lc_pending;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sha3_pend  <= 1'b0;
            sha3_we    <= 1'b0;
            sha3_addr  <= 8'h0;
            sha3_wdata <= 32'h0;
        end else if (data_gnt && sha3_sel) begin
            sha3_pend  <= 1'b1;
            sha3_we    <= data_we;
            sha3_addr  <= data_addr[7:0];
            sha3_wdata <= data_we ? data_wdata : 32'h0;
        end else if (sha3_gnt) begin
            sha3_pend  <= 1'b0;
            sha3_wdata <= 32'h0;
        end
    end

    // ── Instruction port: route to Boot ROM ──────────────────────────────────
    // The data port also maps the ROM region (read-only) so C firmware can
    // read its .rodata/.data constants from memory instead of immediates.
    wire        rom_instr_req   = instr_req && (instr_addr[31:15] == 17'h0);
    wire        rom_data_req    = data_gnt && !data_we && (data_addr[31:15] == 17'h0);
    logic        rom_instr_rvalid;
    logic [31:0] rom_instr_rdata;
    logic        rom_data_rvalid;
    logic [31:0] rom_data_rdata;

    boot_rom #(.ROM_FILE(BOOT_ROM_FILE)) u_boot_rom (
        .clk         (clk),
        .rst_n       (rst_n),
        .instr_req   (rom_instr_req),
        .instr_addr  (instr_addr),
        .instr_rvalid(rom_instr_rvalid),
        .instr_rdata (rom_instr_rdata),
        .data_req    (rom_data_req),
        .data_addr   (data_addr),
        .data_rvalid (rom_data_rvalid),
        .data_rdata  (rom_data_rdata)
    );

    // Return a fault with the response even before boot locks PMP.
    always_ff @(posedge clk) begin
        if (!rst_n)
            instr_err <= 1'b0;
        else
            instr_err <= instr_req && !rom_instr_req;
    end

    always_comb begin
        instr_rvalid = rom_instr_rvalid || instr_err;
        instr_rdata  = rom_instr_rvalid ? rom_instr_rdata : 32'h0000_0013; // NOP (addi x0,x0,0)
    end

    // ── Data port decode ─────────────────────────────────────────────────────
    // Decode the entire page address so MMIO cannot alias at other bases.
    wire data_crypto_sel = (data_addr[31:12] == 20'h10000);
    wire data_periph_sel = (data_addr[31:12] == 20'h20000);
    wire data_ram_sel    = (data_addr[31:16] == 16'h0001) && (data_addr[15:14] == 2'b01 || (!Compact && data_addr[15:14] == 2'b10));
    wire data_rom_sel    = (data_addr[31:15] == 17'h0) && !data_we;
    wire uart_sel        = data_periph_sel && (data_addr[11:8] == 4'h1);
    wire timer_sel       = data_periph_sel && (data_addr[11:8] == 4'h2);
    assign sha3_sel      = data_crypto_sel && (data_addr[11:8] == 4'h0);
    wire kue_sel         = data_crypto_sel && (data_addr[11:8] == 4'h4);
    wire lc_sel          = data_crypto_sel && (data_addr[11:8] == 4'h6);
    wire lc_fault, lc_wipe, lc_ack, lc_bus_err, lc_allowed;
    wire [1:0] lc_state;
    wire [31:0] lc_rdata;
    wire kem_idle, slot_valid, kem_commit;
    wire service_allowed, service_busy, service_sel, service_ack, service_err;
    wire [31:0] service_rdata;
`ifdef QUARC_SE_ADMISSION
    assign se_lifecycle = lc_state;
    assign se_lc_fault = lc_fault;
    assign se_transition = lc_transition || lc_pending;
    assign se_wipe = lc_wipe;
`endif
    wire policy_match = policy_ready && policy_state == lc_state;
    wire blocked = !policy_match || !boot_confirmed || lc_fault || lc_state == 3;
    wire trng_sel        = data_crypto_sel && (data_addr[11:8] == 4'h5) && !blocked;
`ifdef QUARC_SE_HOST
    wire kem_sel = 1'b0;
`elsif QUARC_SE_CRYPTO
    // Unmap the processor command aperture. Only the sequencer can submit.
    wire kem_sel = 1'b0;
`else
    wire kem_sel         = kue_sel && !blocked;
`endif
    wire ntt_sel         = data_crypto_sel && (data_addr[11:8] == 4'h8);

    // Local 8-bit register offset for each peripheral
    wire [7:0] periph_addr = data_addr[7:0];

    wire boot_sel = data_crypto_sel && data_addr[11:8] == 4'h7;
    assign boot_confirm = rst_n && data_gnt && boot_sel && data_we &&
                          periph_addr == 8 && data_be == 15 &&
                          data_wdata == 32'h5141_5243 && !boot_confirmed;
    logic boot_ack, boot_err;
    logic [31:0] boot_rdata;
    always_ff @(posedge clk) begin
        boot_ack <= rst_n && data_gnt && boot_sel;
        boot_err <= 0;
        boot_rdata <= 0;
        if (rst_n && data_gnt && boot_sel) begin
            if (data_we) boot_err <= !boot_confirm;
            else case (periph_addr)
                0: boot_rdata <= version_floor;
                4: boot_rdata <= image_version;
                8: boot_rdata <= {31'b0,boot_confirmed};
                default: boot_err <= 1;
            endcase
        end
    end

    // ── UART ─────────────────────────────────────────────────────────────────
    logic        uart_ack;
    logic [31:0] uart_rdata;
    logic        uart_irq;

    uart #(.CLK_FREQ(CLK_FREQ)) u_uart (
        .clk       (clk),
        .rst_n     (rst_n),
        .bus_req   (data_gnt && uart_sel),
        .bus_we    (data_we),
        .bus_addr  (periph_addr),
        .bus_wdata (data_wdata),
        .bus_rdata (uart_rdata),
        .bus_ack   (uart_ack),
        .uart_tx   (uart_tx),
        .uart_rx   (uart_rx),
        .irq_rx    (uart_irq)
    );

    // ── Timer ────────────────────────────────────────────────────────────────
    logic        timer_ack;
    logic [31:0] timer_rdata;
    logic        timer_irq;

    timer #(.CLK_FREQ(CLK_FREQ), .WDT_DEFAULT(CLK_FREQ / 10)) u_timer (
        .clk       (clk),
        .rst_n     (rst_n),
        .bus_req   (data_gnt && timer_sel),
        .bus_we    (data_we),
        .bus_addr  (periph_addr),
        .bus_wdata (data_wdata),
        .bus_rdata (timer_rdata),
        .bus_ack   (timer_ack),
        .timer_irq (timer_irq),
        .wdt_rst   (wdt_rst)
    );

    assign irq_timer    = timer_irq;

    // NTT wires (declared before use in irq_external)
    logic        ntt_ack;
    logic [31:0] ntt_rdata;
    logic        ntt_irq;

    // ── SHA-3 / SHAKE (base 0x1000_0000) ─────────────────────────────────────
    // Masked core. It withholds sha3_gnt while it is working.
    logic [31:0] sha3_rdata;
    logic        sha3_irq;

`ifdef QUARC_SE_HOST
    wire ram_clean, ram_fault, peripheral_clean, peripheral_fault;
    wire sha_we, sha_bad, ntt_enable, ntt_req, ntt_we, scrub_ack;
    wire [5:0] sha_addr;
    wire [31:0] scrub_rdata;
    wire ntt_done;
    assign ntt_irq = !se_hold && ntt_done;
    assign se_ram_clean = ram_clean && peripheral_clean;
    assign se_ram_fault = ram_fault || peripheral_fault;
    quarc_se_peripheral_scrub scrubber (
        .clk, .por_n(se_por_n), .hold(se_hold),
        .clean(peripheral_clean), .fault(peripheral_fault),
        .sha_we, .sha_addr, .sha_bad, .ntt_enable, .ntt_req, .ntt_we,
        .ntt_ack(scrub_ack), .ntt_done, .ntt_rdata(scrub_rdata)
    );
`endif

    sha3_masked u_sha3 (
`ifdef QUARC_SE_HOST
        .scrub(se_hold), .scrub_we(sha_we), .scrub_addr(sha_addr), .scrub_bad(sha_bad),
`endif
        .clk       (clk),
        .rst_n     (rst_n),
        .bus_req   (sha3_pend),
        .bus_we    (sha3_we),
        .bus_addr  (sha3_addr),
        .bus_wdata (sha3_wdata),
        .bus_gnt   (sha3_gnt),
        .bus_rdata (sha3_rdata),
        .irq_done  (sha3_irq)
    );

    // ── NTT (base 0x1000_0800) ───────────────────────────────────────────────
    ntt u_ntt (
        .clk       (clk),
`ifdef QUARC_SE_HOST
        .rst_n     (se_hold ? se_por_n && ntt_enable : rst_n),
        .bus_req   (!se_hold && data_gnt && ntt_sel),
        .c_req(ntt_req), .c_we(ntt_we), .c_addr(ntt_we ? 8'h00 : 8'h08),
        .c_wdata(32'h14), // START | OpWipe
        .c_rdata(scrub_rdata), .c_ack(scrub_ack), .irq_done(ntt_done),
`else
        .rst_n     (rst_n),
        .bus_req   (data_gnt && ntt_sel),
        .c_req(1'b0), .c_we(1'b0), .c_addr(8'h00), .c_wdata(32'h0),
        .c_rdata(), .c_ack(), .irq_done(ntt_irq),
`endif
        .bus_we    (data_we),
        .bus_addr  (data_addr[7:0]),
        .bus_wdata (data_wdata),
        .bus_rdata (ntt_rdata),
        .bus_ack   (ntt_ack)
    );

    // ── TRNG (base 0x1000_0500) ──────────────────────────────────────────────
    logic        noise_en, noise, trng_irq;
    logic [31:0] trng_rdata;

    noise_source u_noise (.clk(clk), .en(noise_en), .noise(noise));

    trng u_trng (
        .clk        (clk),
        .rst_n      (rst_n),
        .noise_en   (noise_en),
        .noise      (noise),
        .bus_req    (data_gnt && trng_sel),
        .bus_we     (data_we),
        .bus_addr   (data_addr[7:0]),
        .bus_wdata  (data_wdata),
        .bus_rdata  (trng_rdata),
        .irq_health (trng_irq)
    );
    // Map KUE command nibbles to the lifecycle command table. Unknown
    // commands never get a grant, even with a valid slot and complete input.
    logic [7:0] lc_command;
    always_comb begin
        case (data_wdata[3:0])
            4'd1: lc_command = 8'h12;
            4'd2: lc_command = 8'h10;
            4'd5: lc_command = 8'h11;
            default: lc_command = 0;
        endcase
    end

    // Pulse private reset once per wipe, then let the existing boot scrub
    // overwrite both banks and clear engine scratch before acknowledging.
`ifdef QUARC_CRYPTO_SIGN
    wire signing_clean = sign_wiped;
`else
    wire signing_clean = 1'b1;
`endif
    logic wiping;
`ifdef QUARC_SE_HOST
    // Keep lifecycle state live while the CPU and peripheral bus are reset.
    // Arm on the first RMA request edge, then accept the aggregate result.
    wire lifecycle_n = se_por_n;
    always_ff @(posedge clk) wiping <= se_por_n && lc_wipe;
    wire wipe_complete = wiping && se_cleanup_done;
`else
    wire lifecycle_n = rst_n;
    always_ff @(posedge clk) wiping <= rst_n && lc_wipe;
`ifdef QUARC_CRYPTO_RETAIN
    wire retention_done, restoring;
`ifdef QUARC_CRYPTO_FRAM
    assign fram_clean = retention_done;
`endif
    wire kem_rst_n = rst_n;
    wire wipe_complete = wiping && retention_done;
`else
    wire kem_rst_n = rst_n && !(lc_wipe && !wiping);
    wire wipe_complete = wiping && kem_idle;
`endif
`endif
    // Recovery occurs while reset is asserted. During a live update,
    // acknowledge only after loading the verified, published record.
    wire published = policy_done && policy_ready && lc_pending;
    always_ff @(posedge clk) begin
        if (!rst_n) lc_pending <= 0;
        else if (lc_advance) lc_pending <= 1;
        else if (published) lc_pending <= 0;
    end
    logic lc_ack_q;
    always_ff @(posedge clk) begin
        if (!rst_n || lc_done) lc_ack_q <= 0;
        else if (published) lc_ack_q <= 1;
    end
    assign lc_done = rst_n && lc_ack_q && policy_match && !lc_fault && !lc_wipe;
    lifecycle #(.Managed(1)) u_lifecycle (
        .cold_n(1'b1),
        .restore((!rst_n && policy_ready) || published),
        .restored_state(policy_state), .advance(lc_advance),
        .clk(clk), .rst_n(lifecycle_n), .bus_req(data_gnt && lc_sel),
        .bus_we(data_we), .bus_addr(periph_addr), .bus_rdata(lc_rdata),
        .bus_ack(lc_ack), .bus_err(lc_bus_err),
        .command(lc_command), .allowed(lc_allowed),
        .transition(lc_transition), .authorized(lc_authorized && policy_match && boot_confirmed && !lc_pending), .target(lc_target),
        .root_valid(lc_root_valid), .slot_valid(slot_valid), .clients_idle(kem_idle && !service_busy),
        .transition_done(), .transition_err(lc_error),
        .wipe_req(lc_wipe), .wipe_done(wipe_complete && signing_clean),
        .state(lc_state), .fault(lc_fault)
    );

`ifdef QUARC_CRYPTO_SIGN
    // The slot and verifier must be able to finish overwriting RAM even
    // when the CPU and mailbox remain in reset after a lost grant.
    wire signing_raw_ready, signing_raw_valid, signing_raw_fail;
    wire [31:0] signing_raw_word;
    kem_entropy signing_entropy (
        .clk, .rst_n(rst_n), .ready(signing_raw_ready), .valid(signing_raw_valid),
        .fail(signing_raw_fail), .word_out(signing_raw_word)
    );

`ifdef QUARC_SIGN_AUTH
    wire authority_grant, authority_fault, supervisor_fault;
    wire [255:0] signing_binding;
    quarc_sign_authority authority (
        .clk, .cold_n(sign_cold_n), .access_i(sign_access),
        .eligible(sign_platform_live && rst_n && !blocked && lc_state == 2 &&
                  !lc_pending && !lc_transition && !lc_wipe && !signing_raw_fail),
        .sealed_i(sign_sealed), .revoke_i(sign_revoke), .owner_i(sign_owner),
        .anchor_i(sign_anchor), .nonce_i(sign_nonce),
        .grant_o(authority_grant), .fault_o(authority_fault),
        .binding_o(signing_binding), .challenge_o(sign_challenge)
    );
    assign sign_fault = authority_fault || supervisor_fault || signing_raw_fail;
    quarc_sign_supervisor signing_service (
        .clk, .rst_n(sign_cold_n), .grant_i(authority_grant),
        .policy_valid_i(policy_ready), .policy_fault_i(!policy_match),
        .lifecycle_fault_i(lc_fault), .policy_state_i(policy_state), .lifecycle_i(lc_state),
        .boot_confirmed_i(boot_confirmed), .transition_i(lc_transition || lc_pending),
        .owner_i(sign_owner), .anchor_i(sign_anchor), .challenge_i(signing_binding),
        .raw_ready(signing_raw_ready), .raw_valid(signing_raw_valid),
        .raw_fail(signing_raw_fail), .raw_word(signing_raw_word),
        .start_i(sign_request), .payload_i(sign_payload), .ready_o(sign_ready),
        .valid_i(sign_proof_valid), .last_i(sign_proof_last), .byte_i(sign_proof),
        .accept_o(sign_proof_ready), .valid_o(sign_valid), .last_o(sign_last),
        .byte_o(sign_byte), .accept_i(sign_accept), .done_o(sign_done),
        .fault_o(supervisor_fault), .wiped_o(sign_wiped)
    );
`else
    // A requested wipe stops the watchdog and immediately isolates all
    // service outputs via wipe_i. Withdrawing the grant as well would
    // report an ownership fault on every occupied slot being erased.
    wire signing_grant = rst_n && sign_access && !blocked && lc_state == 2 &&
                         !lc_pending && !lc_transition && !lc_wipe;
    wire signing_epoch = signing_grant && !sign_wipe;
    // Signing can require several rejection attempts. Keep its deadline
    // independent of the shorter firmware mailbox watchdog.
    logic generating, signing;
    wire signer_fault;
    always_ff @(posedge clk) begin
        if (!signing_epoch || signer_fault || sign_timeout) begin
            generating <= 0;
            signing <= 0;
        end else begin
            if (sign_generate && sign_generate_ready) generating <= 1;
            else if (sign_key_valid) generating <= 0;
            if (sign_request && sign_ready) signing <= 1;
            else if (sign_last && sign_accept) signing <= 0;
        end
    end
    quarc_crypto_watchdog #(.CounterBits(25)) signing_watchdog (
        .clk_i(clk), .grant_i(signing_epoch), .pending_i(generating || signing),
        .timeout_o(sign_timeout), .restart_o()
    );
    assign sign_fault = sign_timeout || signer_fault;
    quarc_managed_sign #(.SharedXof(1)) signing_service (
        .clk, .rst_n(sign_cold_n), .wipe_i(!rst_n || lc_wipe || sign_wipe || sign_timeout),
        .policy_valid_i(policy_ready), .policy_fault_i(!policy_match),
        .lifecycle_fault_i(lc_fault), .policy_state_i(policy_state), .lifecycle_i(lc_state),
        .boot_confirmed_i(boot_confirmed), .transition_i(lc_transition || lc_pending),
        .grant_i(signing_grant), .owner_i(sign_owner),
        .generate_grant_i(sign_generate_grant), .sign_grant_i(sign_grant),
        .raw_ready(signing_raw_ready), .raw_valid(signing_raw_valid),
        .raw_fail(signing_raw_fail), .raw_word(signing_raw_word),
        .generate_i(sign_generate), .sign_i(sign_request),
        .generate_ready(sign_generate_ready), .sign_ready, .key_valid(sign_key_valid),
        .fault(signer_fault), .wiped(sign_wiped),
        .public_addr(sign_pk_addr), .public_byte(sign_pk_byte),
        .message_bytes(sign_length), .message_byte(sign_message),
        .message_valid(sign_message_valid), .message_last(sign_message_last),
        .message_ready(sign_message_ready), .signature_byte(sign_byte),
        .signature_valid(sign_valid), .signature_last(sign_last), .signature_ready(sign_accept)
    );
`endif

`endif
    // Private ML-KEM engine. The shared secret terminates at the private
    // session registers until a channel engine consumes it. No CPU readback.
    wire kue_ack, kue_done, kue_error;
    wire [31:0] kue_rdata;
`ifndef QUARC_SE_HOST
    wire kem_valid, kem_fail, kem_ready;
    wire [31:0] kem_word;
    (* keep *) wire session_valid;
    (* keep *) wire [255:0] session0, session1;
    wire kem_session_valid;
    wire [255:0] kem_session0, kem_session1;
    assign session_valid = rst_n && !blocked && kem_session_valid;
    assign session0 = session_valid ? kem_session0 : 0;
    assign session1 = session_valid ? kem_session1 : 0;
`ifdef QUARC_CRYPTO_DRBG
    wire raw_ready, raw_valid, raw_fail;
    wire [31:0] raw_word;
    kem_entropy private_entropy (
        .clk(clk), .rst_n(rst_n), .ready(raw_ready), .valid(raw_valid),
        .fail(raw_fail), .word_out(raw_word)
    );
    quarc_random private_random (
        .clk(clk), .rst_n(rst_n && !lc_wipe && !blocked && !lc_pending),
        .raw_ready(raw_ready), .raw_valid(raw_valid), .raw_word(raw_word), .raw_fail(raw_fail),
        .ready(kem_ready), .valid(kem_valid), .fail(kem_fail), .word_out(kem_word)
    );
`else
    kem_entropy private_entropy (
        .clk(clk), .rst_n(rst_n), .ready(kem_ready), .valid(kem_valid),
        .fail(kem_fail), .word_out(kem_word)
    );
`endif
`endif
`ifdef QUARC_CRYPTO
    wire pending;
`ifdef QUARC_CRYPTO_RETAIN
    assign service_pending = rst_n && !blocked && !lc_pending && (pending || restoring);
`else
    assign service_pending = rst_n && !blocked && !lc_pending && pending;
`endif
    assign service_sel = data_crypto_sel && data_addr[11:8] == 4'h9 && !blocked;
    quarc_crypto_service service (
        .clk(clk), .rst_n(rst_n), .live(rst_n && !blocked && !lc_pending && !kem_fail),
        .slot_mask(slot_mask), .psel(psel), .penable(penable), .pwrite(pwrite),
        .paddr(paddr), .pprot(pprot), .pstrb(pstrb), .pwdata(pwdata),
        .pready(pready), .pslverr(pslverr), .irq(irq), .prdata(prdata),
        .req(data_gnt && service_sel), .we(data_we), .be(data_be),
        .addr(periph_addr), .wdata(data_wdata), .rdata(service_rdata),
        .ack(service_ack), .error(service_err), .kem_idle(kem_idle),
        .kem_submit(data_gnt && kem_sel && data_we && periph_addr == 0),
        .kem_commit(kem_commit), .authorized(service_allowed), .busy(service_busy),
        .pending(pending)
    );
`else
    assign service_allowed = 1;
    assign service_busy = 0;
    assign service_sel = 0;
    assign service_ack = 0;
    assign service_err = 0;
    assign service_rdata = 0;
`endif
`ifdef QUARC_SE_HOST
    // Only the channel owns a KEM. Field lifecycle transitions stay disabled.
    assign kem_idle = 0;
    assign slot_valid = 0;
    assign kem_commit = 0;
    assign kue_ack = 0;
    assign kue_done = 0;
    assign kue_error = 0;
    assign kue_rdata = 0;
`elsif QUARC_SE_CRYPTO
    assign kue_ack = 0;
    assign kue_done = 0;
    assign kue_error = 0;
    assign kue_rdata = 0;
    quarc_crypto u_crypto (
        .clk_i(clk), .rst_ni(kem_rst_n),
        .access_i(access_i && !blocked && !lc_pending && !lc_transition && !lc_wipe),
        .abort_i, .lifecycle_i(lc_state), .slot_mask_i(slot_mask),
        .idle_o(kem_idle), .slot_valid_o(slot_valid), .timeout_o,
        .psel_i(psel), .penable_i(penable), .pwrite_i(pwrite), .paddr_i(paddr),
        .pprot_i(pprot), .pstrb_i(pstrb), .pwdata_i(pwdata),
        .pready_o(pready), .pslverr_o(pslverr), .irq_o(irq), .prdata_o(prdata),
        .entropy_valid_i(kem_valid), .entropy_fail_i(kem_fail),
        .entropy_word_i(kem_word), .entropy_ready_o(kem_ready),
        .session_valid_o(kem_session_valid), .session0_o(kem_session0), .session1_o(kem_session1)
    );
`else
    kem_private #(.OmitSlotZero(OmitSlotZero)) u_kem (
`ifdef QUARC_CRYPTO_RETAIN
`ifdef QUARC_CRYPTO_FRAM
        .fram_cs_n, .fram_sck, .fram_mosi, .fram_miso,
`endif
        .storage_fault,
        .cold_n(retention_cold_n), .wipe_all(retention_wipe || lc_wipe || kem_fail),
        .wipe_done(retention_done), .restoring(restoring),
        .retain_grant(!blocked && !lc_pending && slot_mask[1] && !retention_wipe),
        .restore_allowed(lc_state == 1 || lc_state == 2),
`endif
        .clk(clk), .rst_n(kem_rst_n),
        .commit(kem_commit), .command_allowed(lc_allowed && !blocked && service_allowed), .idle(kem_idle), .slot_valid(slot_valid),
        .bus_req(data_gnt && kem_sel), .bus_we(data_we), .bus_be(data_be),
        .bus_addr(periph_addr), .bus_wdata(data_wdata),
        .bus_rdata(kue_rdata), .bus_ack(kue_ack),
        .irq_done(kue_done), .irq_error(kue_error),
        .entropy_valid(kem_valid), .entropy_fail(kem_fail),
        .entropy_word(kem_word), .entropy_ready(kem_ready),
        .session_valid(kem_session_valid), .session0(kem_session0), .session1(kem_session1)
    );
`endif
    assign irq_external = uart_irq | sha3_irq | ntt_irq | trng_irq | kue_done | kue_error;

    // ── Data RAM (0x0001_4000, 32 KiB or 16 KiB compact) ────────────────────────────────────────
    logic        ram_rvalid;
    logic [31:0] ram_rdata;

`ifdef QUARC_SE_HOST
    quarc_se_ram #(.Compact(Compact)) u_data_ram (
        .por_n(se_por_n), .hold(se_hold), .clean(ram_clean), .fault(ram_fault),
`else
    data_ram #(.Compact(Compact)) u_data_ram (
`endif
        .clk    (clk),
        .rst_n  (rst_n),
        .req    (data_gnt && data_ram_sel),
        .we     (data_we),
        .be     (data_be),
        .addr   (data_addr),
        .wdata  (data_wdata),
        .rvalid (ram_rvalid),
        .rdata  (ram_rdata)
    );

    // ── SPI slave (stub for Phase 0) ─────────────────────────────────────────
    // Tie outputs so the pins are driven; module gets implemented in Phase 7.
    assign spi_miso = 1'b0;
    wire   spi_unused = &{1'b0, spi_sck, spi_mosi, spi_cs_n};

    // ── Data response mux ────────────────────────────────────────────────────
    // Latch which device responded so we can mux rdata one cycle later.
    logic uart_sel_q, timer_sel_q, trng_sel_q, ntt_sel_q, ram_sel_q, rom_sel_q, unmapped_q, was_read_q;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            uart_sel_q  <= 1'b0;
            timer_sel_q <= 1'b0;
            trng_sel_q  <= 1'b0;
            ntt_sel_q   <= 1'b0;
            ram_sel_q   <= 1'b0;
            rom_sel_q   <= 1'b0;
            unmapped_q  <= 1'b0;
            was_read_q  <= 1'b0;
        end else if (data_gnt) begin
            uart_sel_q  <= uart_sel;
            timer_sel_q <= timer_sel;
            trng_sel_q  <= trng_sel;
            ntt_sel_q   <= ntt_sel;
            ram_sel_q   <= data_ram_sel;
            rom_sel_q   <= data_rom_sel;
            unmapped_q  <= !(data_ram_sel || data_rom_sel || uart_sel || timer_sel ||
                               sha3_sel || kem_sel || trng_sel || ntt_sel || lc_sel || boot_sel || service_sel);
            was_read_q  <= !data_we;
        end else begin
            uart_sel_q  <= 1'b0;
            timer_sel_q <= 1'b0;
            trng_sel_q  <= 1'b0;
            ntt_sel_q   <= 1'b0;
            ram_sel_q   <= 1'b0;
            rom_sel_q   <= 1'b0;
            unmapped_q  <= 1'b0;
            was_read_q  <= 1'b0;
        end
    end

    // Response one cycle after the request, or after SHA-3 took it
    logic data_req_q, sha3_rsp_q;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            data_req_q <= 1'b0;
            sha3_rsp_q <= 1'b0;
        end else begin
            data_req_q <= (data_gnt && !sha3_sel) || sha3_gnt;
            sha3_rsp_q <= sha3_gnt;
        end
    end

    always_comb begin
        data_rvalid = data_req_q;
        data_err    = unmapped_q || lc_bus_err || boot_err || service_err;
        if (uart_sel_q && was_read_q)
            data_rdata = uart_rdata;
        else if (timer_sel_q && was_read_q)
            data_rdata = timer_rdata;
        else if (sha3_rsp_q)
            data_rdata = sha3_rdata;
        else if (service_ack)
            data_rdata = service_rdata;
        else if (boot_ack)
            data_rdata = boot_rdata;
        else if (lc_ack)
            data_rdata = lc_rdata;
        else if (kue_ack)
            data_rdata = kue_rdata;
        else if (trng_sel_q && was_read_q)
            data_rdata = trng_rdata;
        else if (ntt_sel_q && was_read_q)
            data_rdata = ntt_rdata;
        else if (ram_sel_q && was_read_q)
            data_rdata = ram_rdata;
        else if (rom_sel_q && was_read_q)
            data_rdata = rom_data_rdata;
        else
            data_rdata = 32'h0;
    end

    // Touch the ack signals so synth doesn't warn — they're not used in Phase 0
    // because we always rvalid one cycle after req.
    wire ack_unused = &{1'b0, uart_ack, timer_ack, ntt_ack};

    // ── LEDs ─────────────────────────────────────────────────────────────────
    // led[0]: heartbeat from timer IRQ (toggled in firmware via memory write)
    // led[1]: UART activity blink
    // led[2]: reserved
    // For Phase 0 hardware bring-up we drive a free-running heartbeat off the
    // 25 MHz clock so the board shows life even if firmware stalls.
    logic [23:0] heartbeat;
    always_ff @(posedge clk) begin
        if (!rst_n) heartbeat <= 24'd0;
        else        heartbeat <= heartbeat + 24'd1;
    end
    always_comb begin
        led[0] = heartbeat[23];     // ~1.5 Hz at 25 MHz
        led[1] = ~uart_tx;          // dim during idle (uart_tx idles high)
        led[2] = wdt_rst;           // pulse on watchdog timeout
    end

`ifdef FORMAL
    // Keep the real lifecycle and decoder. Peripheral responses are abstract.
    wire [9:0] selects = {boot_sel, data_rom_sel, data_ram_sel, sha3_sel, kem_sel,
                          trng_sel, lc_sel, ntt_sel, uart_sel, timer_sel};
    logic past_valid = 0;
    always @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!rst_n);
        assert($onehot0(selects));
        if (Compact && data_addr >= 32'h0001_8000 && data_addr < 32'h0001_c000)
            assert(selects == 0);
        if (data_addr[31:12] == 20'h00020) assert(selects == 0);
        if (blocked) begin
            assert(!kem_sel && !trng_sel);
            assert(!session_valid && session0 == 0 && session1 == 0);
        end
        if (lc_transition) assert(!lc_allowed);
        if (!policy_ready || lc_pending) assert(!data_gnt);
        if (lc_done) assert(policy_match && !lc_fault && !lc_wipe);
        if (lc_advance) assert(policy_match && boot_confirmed && !lc_pending && kem_idle);
        if (!policy_match || !boot_confirmed) assert(!kem_sel && !session_valid);
        if (boot_confirm) begin
            assert(data_gnt && data_we && data_be == 15 && !boot_confirmed);
            assert(data_addr == 32'h1000_0708 && data_wdata == 32'h5141_5243);
        end
        if (lc_allowed) begin
            case (data_wdata[3:0])
                1, 5: assert(lc_state == 1 || lc_state == 2);
                2: assert(lc_state == 0 || lc_state == 1);
                default: assert(0);
            endcase
        end
        if (past_valid && $past(rst_n && data_gnt)) begin
            if ($past(selects == 0)) assert(data_rvalid && data_err);
            if ($past(boot_sel && data_we && !boot_confirm)) assert(data_rvalid && data_err);
            if ($past(lc_sel)) begin
                assert(data_rvalid && lc_ack);
                assert(data_err == $past(data_we || data_addr[7:0] != 0));
            end
        end
    end
`endif
endmodule

`default_nettype wire
