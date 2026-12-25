// top.sv - Quarc SoC top-level
// Instantiates Ibex and the system bus. The bus instantiates all peripherals.

`default_nettype none
`timescale 1ns/1ps

module quarc_top #(
    parameter BOOT_ROM_FILE = "fw/boot.hex",
    // Ibex register file: 0 = flip-flops (chip), 1 = distributed RAM (FPGA)
    parameter int IBEX_REGFILE = 0
) (
    input  wire         clk_25mhz,
    input  wire         uart_rx,
    output logic        uart_tx,
    input  wire         spi_sck,
    input  wire         spi_mosi,
    output logic        spi_miso,
    input  wire         spi_cs_n,
    output logic [2:0]  led
);

    // Clock and reset
    localparam int CLK_FREQ = 25_000_000;   // what clock_gen delivers
    logic clk, locked;
    clock_gen u_clock (.clk_in(clk_25mhz), .clk(clk), .locked(locked));

    logic [1:0] locked_q = 2'b00;
    always_ff @(posedge clk) locked_q <= {locked_q[0], locked};

    // Power-on reset: hold rst_n low for 32 cycles once the clock is stable.
    logic [4:0] por_cnt = 5'd0;
    logic       rst_n   = 1'b0;
    always_ff @(posedge clk) begin
        if (!locked_q[1]) begin
            por_cnt <= 5'd0;
            rst_n   <= 1'b0;
        end else if (por_cnt != 5'd31) begin
            por_cnt <= por_cnt + 5'd1;
            rst_n   <= 1'b0;
        end else begin
            rst_n   <= 1'b1;
        end
    end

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

    // Ibex core
    // After sv2v conversion, struct-typed ports become flat bit vectors:
    //   prim_ram_1p_pkg::ram_1p_cfg_t      -> [9:0]
    //   ibex_mubi_t                        -> [3:0]    (IbexMuBiOn = 4'b0101)
    // Unused outputs are left unconnected.
    // Configuration: lowRISC's supported maxperf-pmp-bmbalanced. Change it only
    // to another configuration that ibex_configs.yaml lists as supported.
    ibex_top #(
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
        .instr_rdata_intg_i        (7'b0),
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
        .data_rdata_intg_i         (7'b0),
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
        .alert_minor_o             (),
        .alert_major_internal_o    (),
        .alert_major_bus_o         (),
        .core_sleep_o              ()
    );

    // Capture only PMP-checked requests. Ibex holds the request until grant.
    // Return the downstream grant for the captured request, breaking the
    // combinational path from the CPU address adder through PMP back to Ibex.
    assign cpu_gnt = data_gnt;
    always_ff @(posedge clk) begin
        if (!rst_n || data_gnt) begin
            {data_req, data_we, data_be, data_addr, data_wdata} <= '0;
        end else if (!data_req && cpu_req) begin
            data_req   <= 1'b1;
            data_we    <= cpu_we;
            data_be    <= cpu_be;
            data_addr  <= cpu_addr;
            data_wdata <= cpu_we ? cpu_wdata : 32'b0;
        end
    end

    // System bus + peripherals
    quarc_bus #(.BOOT_ROM_FILE(BOOT_ROM_FILE), .CLK_FREQ(CLK_FREQ)) u_bus (
        .clk          (clk),
        .rst_n        (rst_n),
        // Ibex instruction port
        .instr_req    (instr_req),
        .instr_addr   (instr_addr),
        .instr_gnt    (instr_gnt),
        .instr_rvalid (instr_rvalid),
        .instr_rdata  (instr_rdata),
        .instr_err    (instr_err),
        // Ibex data port
        .data_req     (data_req),
        .data_we      (data_we),
        .data_be      (data_be),
        .data_addr    (data_addr),
        .data_wdata   (data_wdata),
        .data_gnt     (data_gnt),
        .data_rvalid  (data_rvalid),
        .data_rdata   (data_rdata),
        .data_err     (data_err),
        // Interrupts back to Ibex
        .irq_timer    (irq_timer),
        .irq_external (irq_external),
        // External pins
        .uart_tx      (uart_tx),
        .uart_rx      (uart_rx),
        .spi_sck      (spi_sck),
        .spi_mosi     (spi_mosi),
        .spi_miso     (spi_miso),
        .spi_cs_n     (spi_cs_n),
        .led          (led)
    );

`ifdef FORMAL
    // The request proof drives arbitrary CPU requests and bus grants.
    logic past_valid = 0;
    wire [68:0] payload = {data_we, data_be, data_addr, data_wdata};
    always_ff @(posedge clk) begin
        past_valid <= 1;
        assume(!data_gnt || data_req);
        if (past_valid && $past(rst_n && cpu_req && !cpu_gnt)) begin
            assume(cpu_req);
            assume({cpu_we, cpu_be, cpu_addr} == $past({cpu_we, cpu_be, cpu_addr}));
            if (cpu_we) assume(cpu_wdata == $past(cpu_wdata));
        end
        if (past_valid) begin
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
            end else if ($past(cpu_req)) begin
                assert(data_req);
                assert({data_we, data_be, data_addr} == $past({cpu_we, cpu_be, cpu_addr}));
                assert(data_wdata == $past(cpu_we ? cpu_wdata : 32'b0));
            end else assert({data_req, payload} == 0);
        end
    end
`endif

endmodule

`default_nettype wire
