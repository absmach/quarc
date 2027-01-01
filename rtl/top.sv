// top.sv - Quarc SoC top-level
// Instantiates Ibex and the system bus. The bus instantiates all peripherals.

`default_nettype none
`timescale 1ns/1ps

module quarc_top #(
`ifdef QUARC_CRYPTO
    parameter BOOT_ROM_FILE = "fw/boot_crypto.hex",
`elsif QUARC_SE_FRAM
    parameter BOOT_ROM_FILE = "build/boot-v2.hex",
`else
    parameter BOOT_ROM_FILE = "fw/boot.hex",
`endif
    parameter BOOT_PIN_FILE = {BOOT_ROM_FILE, ".pin"},
    parameter logic [31:0] MIN_VERSION = 1,
    // Ibex register file: 0 = flip-flops (chip), 1 = distributed RAM (FPGA)
    parameter int IBEX_REGFILE = 0,
    parameter bit Compact = 0,
    parameter bit OmitSlotZero = Compact
) (
`ifdef QUARC_CRYPTO
`ifdef QUARC_CRYPTO_RETAIN
`ifdef QUARC_CRYPTO_FRAM
    output wire fram_cs_n, fram_sck, fram_mosi, fram_clean,
    input wire fram_miso,
`endif
    output wire storage_fault,
    input wire warm_reset_i,
`endif
`ifdef QUARC_CRYPTO_SIGN
`ifdef QUARC_SIGN_AUTH
    output wire lc_done, lc_error,
    // Protected configuration and grant. No CPU or APB mapping.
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
    input wire access_i, abort_i,
    output wire timeout_o,
    input wire lc_transition, lc_authorized, lc_root_valid,
    input wire [1:0] lc_target,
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
`ifdef QUARC_SE_FRAM
    output wire fram_cs_n, fram_sck, fram_mosi,
    input wire fram_miso,
`endif
`ifdef QUARC_SE_ADMISSION
    // Internal status for the SE supervisor. Never a command grant.
    output wire se_eligible_o, se_fault_o,
`endif
`ifdef QUARC_SE_HOST
    // Internal signals for the enclosing SE host profile.
    input wire se_hold, se_cleanup_done,
    output wire se_ram_clean, se_ram_fault,
    output wire se_clk_o, se_por_no, se_retire_allowed_o,
    output wire [1:0] se_policy_o, se_lifecycle_o,
`endif
    input  wire         clk_25mhz,
    input  wire         uart_rx,
    output logic        uart_tx,
    input  wire         spi_sck,
    input  wire         spi_mosi,
    output logic        spi_miso,
    input  wire         spi_cs_n,
    output logic [2:0]  led
);

`ifdef QUARC_SE_CRYPTO
`ifndef QUARC_SE_ADMISSION
    `error "QUARC_SE_CRYPTO requires QUARC_SE_ADMISSION"
`endif
`ifdef QUARC_CRYPTO
    `error "Select either the Ibex mailbox reference or SE hardware dispatch"
`endif
`endif

`ifdef QUARC_SE_HOST
`ifndef QUARC_SE_ADMISSION
    `error "QUARC_SE_HOST requires QUARC_SE_ADMISSION"
`endif
`ifdef QUARC_SE_CRYPTO
    `error "The channel and APB service are exclusive KEM owners"
`endif
`ifdef QUARC_CRYPTO
    `error "The channel and Ibex mailbox cannot share the KEM"
`endif
`endif

    // Clock and reset
    localparam int CLK_FREQ = 25_000_000;   // what clock_gen delivers
    logic clk, locked;
    clock_gen u_clock (.clk_in(clk_25mhz), .clk(clk), .locked(locked));

    logic [1:0] locked_q = 2'b00;
    always_ff @(posedge clk) locked_q <= {locked_q[0], locked};

    // Power-on reset: hold por_n low for 32 cycles once the clock is stable.
    logic [4:0] por_cnt = 5'd0;
    logic       por_n   = 1'b0;
`ifdef QUARC_CRYPTO
    // A grant change ends this volatile ownership epoch. Restart ROM and
    // scrub the complete private engine before admitting another owner.
    logic [7:0] grant_q;
    always_ff @(posedge clk) grant_q <= slot_mask;
    wire grant_live = access_i && !abort_i && grant_q == slot_mask;
    wire service_pending, restart;
    quarc_crypto_watchdog watchdog (
        .clk_i(clk), .grant_i(locked_q[1] && grant_live),
        .pending_i(service_pending), .timeout_o(timeout_o), .restart_o(restart)
    );
    // Restart once so the hardware scrub runs even without a supervisor.
    // Keep APB isolated until the trusted controller ends this grant.
`ifdef QUARC_CRYPTO_RETAIN
    wire owner_live = grant_live && !restart && !warm_reset_i;
`else
    wire owner_live = grant_live && !restart;
`endif
    wire transport_ready, transport_error, transport_irq;
    wire [31:0] transport_data;
    assign pready = timeout_o || transport_ready;
    assign pslverr = timeout_o ? psel && penable : transport_error;
    assign irq = !timeout_o && transport_irq;
    assign prdata = timeout_o ? 0 : transport_data;
`else
    wire owner_live = 1'b1;
`endif
    always_ff @(posedge clk) begin
        if (!locked_q[1] || !owner_live) begin
            por_cnt <= 5'd0;
            por_n   <= 1'b0;
        end else if (por_cnt != 5'd31) begin
            por_cnt <= por_cnt + 5'd1;
            por_n   <= 1'b0;
        end else begin
            por_n   <= 1'b1;
        end
    end

    // The configuration is the trust boundary for this fixed ROM. The
    // pin and minimum version are independent of CPU-visible memory.
    logic [31:0] pin_words [0:8];
`ifndef FORMAL
    initial $readmemh(BOOT_PIN_FILE, pin_words);
`endif
    wire [255:0] digest_pin;
    for (genvar i=0; i<8; i++) assign digest_pin[i*32+:32] = pin_words[i+1];
    wire rst_n, clear_bus, boot_failed, boot_allowed, rejected, confirmed;
    wire boot_req, boot_we, verdict, verified, boot_confirm, bus_gnt;
    wire [31:0] boot_addr, boot_wdata, version_floor;
    wire [2:0] bus_led;
    wire store_ready, store_done, store_fault, store_denied, lc_advance;
    wire [1:0] policy_state;
    wire [31:0] stored_floor;
    wire storage_valid, storage_error, program_ack;
    wire policy_error = store_fault || store_denied || storage_error;
    assign led = {bus_led[2] | boot_failed | policy_error, bus_led[1:0]};

    // Ibex instruction bus
    logic        instr_req;
    logic [31:0] instr_addr;
    logic        instr_gnt;
    logic        instr_rvalid, instr_err;
    logic [31:0] instr_rdata;

    logic cpu_req, cpu_we, cpu_gnt;
    logic [3:0] cpu_be;
    logic [31:0] cpu_addr, cpu_wdata;

    // Ibex data bus
    logic        data_req;
    logic        data_we;
    logic [3:0]  data_be;
    logic [31:0] data_addr;
    logic [31:0] data_wdata;
    logic        data_gnt;
    logic        data_rvalid;
    logic [31:0] data_rdata;
    logic        data_err;

    // Interrupts
    logic        irq_timer;
    logic        irq_external;

`ifdef QUARC_SE_ADMISSION
    wire [2:0] se_cpu_alert;
    wire [1:0] se_lifecycle;
    wire se_lc_fault, se_transition, se_wipe;
`endif
    // Ibex core
    // After sv2v conversion, struct-typed ports become flat bit vectors:
    //   prim_ram_1p_pkg::ram_1p_cfg_t      -> [9:0]
    //   ibex_mubi_t                        -> [3:0]    (IbexMuBiOn = 4'b0101)
    // Unused outputs are left unconnected.
    // Base configuration is lowRISC maxperf-pmp-bmbalanced.
`ifdef QUARC_SE_HOST
    // The SE adds lockstep, register file ECC, a full pipeline reset and bus
    // integrity. Codes are made at the processor port, so they cover the
    // core's own inputs and not the memories.
    localparam bit Secure = 1'b1;
    wire [6:0] instr_intg, data_intg;
    wire [31:0] instr_unused, data_unused;
    prim_secded_inv_39_32_enc u_instr_intg (
        .data_i(instr_rdata), .data_o({instr_intg, instr_unused}));
    prim_secded_inv_39_32_enc u_data_intg (
        .data_i(data_rdata), .data_o({data_intg, data_unused}));
`else
    localparam bit Secure = 1'b0;
    wire [6:0] instr_intg = 7'b0, data_intg = 7'b0;
`endif
    ibex_top #(
        .SecureIbex     (Secure),
        .RegFile        (IBEX_REGFILE),
        .RV32M          (3),           // RV32MSingleCycle
        .RV32B          (1),           // RV32BBalanced
        .BranchTargetALU(1'b1),
        .WritebackStage (1'b1),
        .PMPEnable      (1'b1),
        .PMPGranularity (0),
        .PMPNumRegions  (16)
    ) u_ibex (
        .clk_i                     (clk),
        .rst_ni                    (rst_n),

        .test_en_i                 (1'b0),
        .scan_rst_ni               (1'b1),

        .ram_cfg_i                 (10'b0),

        .hart_id_i                 (32'h0000_0000),
        .boot_addr_i               (32'h0000_0000), // Boot from ROM at 0x0

        .instr_req_o               (instr_req),
        .instr_gnt_i               (instr_gnt),
        .instr_rvalid_i            (instr_rvalid),
        .instr_addr_o              (instr_addr),
        .instr_rdata_i             (instr_rdata),
        .instr_rdata_intg_i        (instr_intg),
        .instr_err_i               (instr_err),

        .data_req_o                (cpu_req),
        .data_gnt_i                (cpu_gnt),
        .data_rvalid_i             (data_rvalid),
        .data_we_o                 (cpu_we),
        .data_be_o                 (cpu_be),
        .data_addr_o               (cpu_addr),
        .data_wdata_o              (cpu_wdata),
        .data_wdata_intg_o         (),
        .data_rdata_i              (data_rdata),
        .data_rdata_intg_i         (data_intg),
        .data_err_i                (data_err),

        .irq_software_i            (1'b0),
        .irq_timer_i               (irq_timer),
        .irq_external_i            (irq_external),
        .irq_fast_i                (15'b0),
        .irq_nm_i                  (1'b0),

        .scramble_key_valid_i      (1'b0),
        .scramble_key_i            (128'b0),
        .scramble_nonce_i          (64'b0),
        .scramble_req_o            (),

        .debug_req_i               (1'b0),
        .crash_dump_o              (),
        .double_fault_seen_o       (),

        .fetch_enable_i            (4'b0101), // IbexMuBiOn
`ifdef QUARC_SE_ADMISSION
        .alert_minor_o             (se_cpu_alert[0]),
        .alert_major_internal_o    (se_cpu_alert[1]),
        .alert_major_bus_o         (se_cpu_alert[2]),
`else
        .alert_minor_o             (),
        .alert_major_internal_o    (),
        .alert_major_bus_o         (),
`endif
        .core_sleep_o              ()
    );

    // Ibex holds its PMP-checked request and payload until grant. Register
    // the request first so the late PMP decision drives a single flop
    // instead of the enables of all 69 payload bits. No early grant.
    logic capture;
    assign cpu_gnt = data_gnt;
    always_ff @(posedge clk) begin
        capture <= rst_n && !capture && !data_req && cpu_req;
        if (!rst_n || data_gnt) begin
            {data_req, data_we, data_be, data_addr, data_wdata} <= '0;
        end else if (capture) begin
            data_req   <= 1'b1;
            data_we    <= cpu_we;
            data_be    <= cpu_be;
            data_addr  <= cpu_addr;
            data_wdata <= cpu_we ? cpu_wdata : 32'b0;
        end
    end

    // Reserved for a trusted provisioning controller. No board pin or
    // software register may assert these grants. The SoC bench drives them.
`ifndef QUARC_CRYPTO
    wire lc_transition = 1'b0;
    wire lc_authorized = 1'b0;
    wire lc_root_valid = 1'b0;
    wire [1:0] lc_target = 2'b00;
`endif

    wire [1:0] bank_we, selector_data;
    wire [67:0] bank_data;
    wire selector_we;
`ifdef QUARC_SE_FRAM
    wire [67:0] bank0, bank1;
    wire [1:0] selector;
    ulx3s_policy u_storage (
        .clk_i(clk), .rst_ni(por_n),
        .storage_valid_o(storage_valid), .storage_error_o(storage_error),
        .program_ack_o(program_ack), .bank0_o(bank0), .bank1_o(bank1),
        .selector_o(selector), .bank_we_i(bank_we), .bank_data_i(bank_data),
        .selector_we_i(selector_we), .selector_data_i(selector_data),
        .cs_no(fram_cs_n), .sck_o(fram_sck), .mosi_o(fram_mosi), .miso_i(fram_miso)
    );
`else
    assign storage_valid = 1'b1;
    assign storage_error = 1'b0;
    assign program_ack = 1'b1;
    // FPGA storage model. These registers have configuration initializers
    // and no warm reset. A silicon implementation needs protected NVM.
    localparam logic [33:0] Factory = {2'b0,MIN_VERSION};
    (* keep *) logic [67:0] bank0 = {~Factory,Factory}, bank1 = 0;
    (* keep *) logic [1:0] selector = 2'b10;
    always_ff @(posedge clk) begin
        if (bank_we[0]) bank0 <= bank_data;
        if (bank_we[1]) bank1 <= bank_data;
        if (selector_we) selector <= selector_data;
    end

`endif

    // A firmware hang restarts the processor domain from ROM measurement.
    // Cold-only state, such as a latched alarm, is not cleared.
    wire wdt_rst;
    logic [3:0] wdt_hold;
    always_ff @(posedge clk) begin
        if (!por_n) wdt_hold <= 0;
        else if (wdt_rst) wdt_hold <= 4'd15;
        else if (wdt_hold != 0) wdt_hold <= wdt_hold - 1'b1;
    end

    logic recovered, confirming;
    logic [31:0] measured_version;
    wire system_n = por_n && owner_live && recovered && !policy_error && wdt_hold == 0
`ifdef QUARC_SE_HOST
                    && !se_hold
`endif
                    ;
    wire finish_confirm = confirming && store_ready && store_done;
    wire policy_ready = store_ready && !confirming;
    always_ff @(posedge clk) begin
        if (!por_n || policy_error) recovered <= 0;
        else if (store_ready && !recovered) begin
`ifdef POLICY_PROOF
            measured_version <= $anyseq;
`else
            measured_version <= pin_words[0];
`endif
            recovered <= 1;
        end
        if (!system_n || finish_confirm) confirming <= 0;
        else if (boot_confirm) confirming <= 1;
    end
    policy_store #(.MinimumVersion(MIN_VERSION)) u_store (
        .program_ack(program_ack),
        .clk(clk), .rst_n(por_n && storage_valid),
        .advance(lc_advance), .target(lc_target),
        .confirm(boot_confirm), .verified_version(measured_version),
        .ready(store_ready), .fault(store_fault), .done(store_done),
        .denied(store_denied), .state(policy_state), .version_floor(stored_floor),
        .bank0(bank0), .bank1(bank1), .selector(selector),
        .bank_we(bank_we), .bank_data(bank_data),
        .selector_we(selector_we), .selector_data(selector_data)
    );
    assign version_floor = stored_floor;
    boot_guard u_guard (
        .clk(clk), .rst_n(system_n), .version(measured_version), .expected(digest_pin),
        .req(boot_req), .we(boot_we), .addr(boot_addr), .wdata(boot_wdata),
        .gnt(bus_gnt), .rvalid(data_rvalid), .err(data_err), .rdata(data_rdata),
        .verdict(verdict), .verified(verified), .boot_allowed(boot_allowed),
        .rejected(rejected), .clear_bus(clear_bus), .run(rst_n), .failed(boot_failed)
    );
    rollback #(.MinimumVersion(MIN_VERSION)) u_rollback (
        .cold_n(1'b1),
        .clk(clk), .rst_n(system_n), .verdict(verdict),
        .image_verified(verified && store_ready && measured_version >= stored_floor),
        .image_version(measured_version), .confirm(finish_confirm),
        .boot_allowed(boot_allowed), .rejected(rejected), .confirmed(confirmed),
        .counter(), .bus_req(1'b0), .bus_we(1'b0), .bus_addr(8'b0),
        .bus_rdata(), .bus_ack(), .bus_err()
    );
    assign data_gnt = rst_n && bus_gnt;
`ifdef QUARC_SE_ADMISSION
`ifdef QUARC_SE_HOST
    assign se_clk_o = clk;
    assign se_por_no = por_n;
    assign se_policy_o = policy_state;
    assign se_lifecycle_o = se_lifecycle;
    // Invalid lifecycle encodings also decode to RMA for access denial.
    // Permanent retirement requires independently recovered policy.
    assign se_retire_allowed_o = por_n && recovered && policy_ready && !policy_error &&
                                 !se_lc_fault && !se_transition &&
                                 policy_state == 2'd3 && se_lifecycle == 2'd3;
`endif
    quarc_se_admission u_se_admission (
        .clk, .cold_n(por_n), .run(rst_n), .confirmed, .boot_failed,
        .policy_ready, .policy_fault(policy_error), .policy_state,
        .lifecycle_state(se_lifecycle), .lifecycle_fault(se_lc_fault),
        .transition(se_transition), .wipe(se_wipe), .cpu_alert(se_cpu_alert),
        .eligible(se_eligible_o), .fault(se_fault_o)
    );
`endif

`ifdef QUARC_REGISTER_FETCH
    wire fetch_req, fetch_valid, fetch_err;
    wire [31:0] fetch_addr, fetch_data;
    quarc_fetch_stage fetch_stage (
        .clk, .live(rst_n), .req(instr_req), .addr(instr_addr),
        .gnt(instr_gnt), .valid(instr_rvalid), .err(instr_err), .data(instr_rdata),
        .rom_req(fetch_req), .rom_addr(fetch_addr), .rom_valid(fetch_valid),
        .rom_err(fetch_err), .rom_data(fetch_data)
    );
`endif

    // System bus + peripherals
    quarc_bus #(.BOOT_ROM_FILE(BOOT_ROM_FILE), .CLK_FREQ(CLK_FREQ), .Compact(Compact),
                .OmitSlotZero(OmitSlotZero)) u_bus (
        .clk          (clk),
        .rst_n        (system_n && !clear_bus),
`ifdef QUARC_CRYPTO
`ifdef QUARC_CRYPTO_RETAIN
`ifdef QUARC_CRYPTO_FRAM
        .fram_cs_n, .fram_sck, .fram_mosi, .fram_miso, .fram_clean,
`endif
        .storage_fault,
        .retention_cold_n(locked_q[1]), .retention_wipe(!grant_live || timeout_o),
`endif
`ifdef QUARC_CRYPTO_SIGN
        .sign_cold_n(locked_q[1]),
`ifdef QUARC_SIGN_AUTH
        .sign_sealed, .sign_revoke, .sign_access, .sign_owner, .sign_anchor, .sign_nonce,
        .sign_challenge, .sign_request, .sign_payload, .sign_proof, .sign_proof_valid,
        .sign_proof_last, .sign_ready, .sign_proof_ready, .sign_done, .sign_fault, .sign_wiped,
        .sign_platform_live(owner_live && !timeout_o),
`else
        .sign_access(sign_access && !timeout_o),
        .sign_generate_grant, .sign_grant, .sign_wipe, .sign_owner,
        .sign_generate, .sign_request, .sign_generate_ready, .sign_ready,
        .sign_key_valid, .sign_fault, .sign_timeout, .sign_wiped,
        .sign_pk_addr, .sign_pk_byte, .sign_length, .sign_message,
        .sign_message_valid, .sign_message_last, .sign_message_ready,
`endif
        .sign_byte, .sign_valid, .sign_last, .sign_accept,
`endif
        .service_pending(service_pending),
        .slot_mask(slot_mask), .psel(psel && !timeout_o), .penable(penable), .pwrite(pwrite),
        .paddr(paddr), .pprot(pprot), .pstrb(pstrb), .pwdata(pwdata),
        .pready(transport_ready), .pslverr(transport_error),
        .irq(transport_irq), .prdata(transport_data),
`elsif QUARC_SE_CRYPTO
        .access_i(access_i && se_eligible_o), .abort_i, .timeout_o,
        .slot_mask, .psel, .penable, .pwrite, .paddr, .pprot, .pstrb,
        .pwdata, .pready, .pslverr, .irq, .prdata,
`endif
        .version_floor(version_floor), .image_version(measured_version),
        .boot_confirmed(confirmed), .boot_confirm(boot_confirm),
        .policy_ready(policy_ready), .policy_done(store_done), .policy_state(policy_state),
`ifdef QUARC_SE_ADMISSION
`ifdef QUARC_SE_HOST
        .se_por_n(por_n), .se_hold, .se_cleanup_done, .se_ram_clean, .se_ram_fault,
`endif
        .se_lifecycle, .se_lc_fault, .se_transition, .se_wipe,
`endif
        .lc_advance(lc_advance),
`ifdef QUARC_CRYPTO
        .lc_transition(lc_transition && !timeout_o), .lc_authorized(lc_authorized),
`else
        .lc_transition(lc_transition), .lc_authorized(lc_authorized),
`endif
        .lc_target(lc_target), .lc_root_valid(lc_root_valid),
`ifdef QUARC_SIGN_AUTH
        .lc_done, .lc_error,
`else
        .lc_done(), .lc_error(),
`endif
        // Ibex instruction port
`ifdef QUARC_REGISTER_FETCH
        .instr_req    (fetch_req),
        .instr_addr   (fetch_addr),
        .instr_gnt    (),
        .instr_rvalid (fetch_valid),
        .instr_rdata  (fetch_data),
        .instr_err    (fetch_err),
`else
        .instr_req    (rst_n && instr_req),
        .instr_addr   (instr_addr),
        .instr_gnt    (instr_gnt),
        .instr_rvalid (instr_rvalid),
        .instr_rdata  (instr_rdata),
        .instr_err    (instr_err),
`endif
        // Ibex data port
        .data_req     (rst_n ? data_req : boot_req),
        .data_we      (rst_n ? data_we : boot_we),
        .data_be      (rst_n ? data_be : 4'hf),
        .data_addr    (rst_n ? data_addr : boot_addr),
        .data_wdata   (rst_n ? data_wdata : boot_wdata),
        .data_gnt     (bus_gnt),
        .data_rvalid  (data_rvalid),
        .data_rdata   (data_rdata),
        .data_err     (data_err),
        // Interrupts back to Ibex
        .irq_timer    (irq_timer),
        .irq_external (irq_external),
        .wdt_rst      (wdt_rst),
        // External pins
        .uart_tx      (uart_tx),
        .uart_rx      (uart_rx),
        .spi_sck      (spi_sck),
        .spi_mosi     (spi_mosi),
        .spi_miso     (spi_miso),
        .spi_cs_n     (spi_cs_n),
        .led          (bus_led)
    );

`ifdef POLICY_PROOF
    // Abstract the digest result and bus requests. Use the real store,
    // rollback FSM, selector and confirmation path across arbitrary resets.
    logic started = 0;
    wire [33:0] committed = selector[0] ? bank1[33:0] : bank0[33:0];
    always @(posedge clk) begin
        started <= 1;
        if (!started) assume(!por_n);
        if (verdict) assume(system_n && !boot_allowed && !rejected);
        if (boot_confirm) assume(boot_allowed && !confirmed && policy_ready);
        if (lc_advance) assume(confirmed && policy_ready);
        if (!por_n || !recovered || policy_error)
            assert(!boot_allowed && !confirmed);
        if (boot_allowed) assert(measured_version >= committed[31:0]);
        if (confirmed) assert(measured_version == committed[31:0]);
        if (finish_confirm) assert(stored_floor == measured_version);
        if (started) begin
            assert(committed[31:0] >= $past(committed[31:0]));
            assert(committed[33:32] >= $past(committed[33:32]));
            if (confirmed && !$past(confirmed)) assert($past(finish_confirm));
            if (boot_allowed && !$past(boot_allowed))
                assert($past(verdict && verified && store_ready &&
                             measured_version >= stored_floor));
        end
        cover(confirmed && committed[31:0] > MIN_VERSION);
        cover(rejected && measured_version < committed[31:0] && committed[31:0] > MIN_VERSION);
    end
`elsif FORMAL
    // The request proof drives arbitrary CPU requests and bus grants.
    logic past_valid = 0;
    wire [68:0] payload = {data_we, data_be, data_addr, data_wdata};
    always_ff @(posedge clk) begin
        past_valid <= 1;
        // The isolated request register starts under power-on reset.
        if (!past_valid) assume(!rst_n);
        assume(!data_gnt || data_req);
        if (past_valid && $past(rst_n && cpu_req && !cpu_gnt)) begin
            assume(cpu_req);
            assume({cpu_we, cpu_be, cpu_addr} == $past({cpu_we, cpu_be, cpu_addr}));
            if (cpu_we) assume(cpu_wdata == $past(cpu_wdata));
        end
        if (past_valid) begin
            assert(!(capture && data_req));
            assert(capture == $past(rst_n && !capture && !data_req && cpu_req));
            if (capture) begin
                assert(cpu_req);
                assert(payload == 0);
            end
            if ($past(rst_n) && data_req) begin
                assert(cpu_req);
                assert({data_we, data_be, data_addr} == {cpu_we, cpu_be, cpu_addr});
                assert(data_wdata == (cpu_we ? cpu_wdata : 32'b0));
            end
            assert(cpu_gnt == data_gnt);
            if (!$past(rst_n) || $past(data_gnt)) assert({data_req, payload} == 0);
            else if ($past(data_req && !data_gnt)) begin
                assert(data_req);
                assert(payload == $past(payload));
            end else if ($past(capture)) begin
                assert(data_req);
                assert({data_we, data_be, data_addr} == $past({cpu_we, cpu_be, cpu_addr}));
                assert(data_wdata == $past(cpu_we ? cpu_wdata : 32'b0));
            end else assert({data_req, payload} == 0);
        end
    end
`endif

endmodule

`default_nettype wire
