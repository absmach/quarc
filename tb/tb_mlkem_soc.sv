// The firmware only handles public data. Compare sessions on the private
// side, independently of the success code the ROM prints over UART.
`timescale 1ns/1ps
`default_nettype none
module tb_mlkem_soc;
    logic clk = 0;
    always #20 clk = ~clk;
    wire uart_tx;
    quarc_top #(.BOOT_ROM_FILE("fw/boot_mlkem.hex")) dut (
        .clk_25mhz(clk), .uart_rx(1'b1), .uart_tx(uart_tx), .spi_sck(1'b0),
        .spi_mosi(1'b0), .spi_miso(), .spi_cs_n(1'b1), .led()
    );

    logic was_valid = 0;
    logic [255:0] first;
    integer sessions = 0, words = 0;
    wire [255:0] secret = dut.u_bus.session0 ^ dut.u_bus.session1;
    always @(posedge clk) if (dut.rst_n) begin
        if (dut.policy_ready && !dut.u_bus.lc_pending) was_valid <= dut.u_bus.session_valid;
        if (dut.u_bus.session_valid && !was_valid) begin
            if ($isunknown(secret) || secret == 0) $fatal(1,"FAIL: undefined session");
            if (sessions == 0) first <= secret;
            else if (secret !== first) $fatal(1,"FAIL: session mismatch");
            sessions <= sessions + 1;
        end
        if (dut.data_gnt && dut.data_we && dut.data_addr < 32'h10000000) begin
            if (dut.data_addr < 32'h14000 || dut.data_addr >= 32'h144a0)
                $fatal(1,"FAIL: unexpected memory write");
            if (dut.data_wdata !== dut.u_bus.u_kem.engine.pk[words] && words < 296)
                $fatal(1,"FAIL: non-public key data");
            if (words >= 296 && dut.data_wdata !== dut.u_bus.u_kem.engine.ct[words-296])
                $fatal(1,"FAIL: non-public ciphertext data");
            words <= words + 1;
        end
    end

    // Model a trusted controller outside the CPU. The board ties these
    // inputs low until it has an authenticated provisioning source.
    task automatic advance(input logic [1:0] dest, input logic success);
        begin
            @(negedge clk);
            case (dest)
                1: force dut.lc_target = 1;
                2: force dut.lc_target = 2;
                default: force dut.lc_target = 3;
            endcase
            force dut.lc_transition = 1;
            @(negedge clk);
            release dut.lc_transition;
            release dut.lc_target;
            if (success && dest == 3) begin
                wait(dut.u_bus.lc_wipe);
                if (dut.u_bus.lc_done || dut.policy_state !== 3)
                    $fatal(1,"FAIL: RMA ordering");
                return;
            end
            if (success) begin
                while (!dut.u_bus.lc_done && !dut.u_bus.lc_error) begin
                    if (dut.u_bus.session_valid || dut.u_bus.kem_sel)
                        $fatal(1,"FAIL: access during publication");
                    @(negedge clk);
                end
                if (dut.policy_state !== dest) $fatal(1,"FAIL: stored lifecycle");
            end
            if (dut.u_bus.lc_done !== success || dut.u_bus.lc_error !== !success)
                $fatal(1,"FAIL: lifecycle transition %d",dest);
        end
    endtask
    initial begin
        wait(dut.rst_n && dut.u_bus.kem_idle);
        force dut.lc_authorized = 1;
        force dut.lc_root_valid = 1;
        advance(1,0); // empty slots
        wait(dut.u_bus.u_kem.start);
        advance(1,0); // key generation outstanding
        wait(dut.u_bus.slot_valid && dut.u_bus.u_kem.slots.denied);
        release dut.lc_root_valid;
        advance(1,0);
        force dut.lc_root_valid = 1;
        release dut.lc_authorized;
        advance(1,0);
        force dut.lc_authorized = 1;
        advance(1,1);
        wait(dut.u_bus.session_valid);
        advance(2,1);
    end

    localparam real BitNs = 1.0e9 / 115200.0;
    logic [7:0] ch;
    logic [63:0] line = 0;
    initial forever begin
        @(negedge uart_tx);
        #(BitNs * 1.5);
        for (int i=0;i<8;i++) begin ch[i]=uart_tx; #(BitNs); end
        if (ch == 10) begin
            if (line !== "MLKEM OK" || sessions != 2 || words != 568)
                $fatal(1,"FAIL: %s, %d sessions, %d public words",line,sessions,words);
            if (dut.u_bus.u_kem.slots.valid !== 8'h02) $fatal(1,"FAIL: slot state");
            advance(3,1);
            if (dut.u_bus.session_valid || dut.u_bus.session0 !== 0 ||
                dut.u_bus.session1 !== 0 || !dut.u_bus.lc_wipe)
                $fatal(1,"FAIL: RMA session revocation");
            repeat (4352) @(negedge clk);
            if (!dut.u_bus.lc_wipe) $fatal(1,"FAIL: premature wipe acknowledgement");
            wait(!dut.u_bus.lc_wipe);
            @(negedge clk);
            if (!dut.u_bus.lc_done) $fatal(1,"FAIL: missing durable RMA acknowledgement");
            if (dut.u_bus.slot_valid || dut.u_bus.u_kem.result0 !== 0 ||
                dut.u_bus.u_kem.result1 !== 0 || !dut.u_bus.kem_idle)
                $fatal(1,"FAIL: stale RMA state");
            for (int j=0; j<4352; j++)
                if ({dut.u_bus.u_kem.slots.bank0.mem[j],dut.u_bus.u_kem.slots.bank1.mem[j]} !== 0)
                    $fatal(1,"FAIL: RMA slot residue");
            advance(1,0);
            // Recover a committed RMA record. Reset must demand a fresh
            // wipe before the ROM even finishes its next measurement.
            force dut.por_n = 0;
            repeat (4) @(negedge clk);
            release dut.por_n;
            wait(dut.system_n);
            @(negedge clk);
            if (dut.policy_state !== 3 || !dut.u_bus.lc_wipe ||
                dut.u_bus.session_valid || dut.u_bus.lc_done)
                $fatal(1,"FAIL: RMA was not restored");
            repeat (4352) @(negedge clk);
            if (!dut.u_bus.lc_wipe) $fatal(1,"FAIL: skipped RMA reset scrub");
            wait(!dut.u_bus.lc_wipe);
            if (!dut.u_bus.kem_idle || dut.u_bus.slot_valid || dut.u_bus.session_valid)
                $fatal(1,"FAIL: RMA reset left private state");
            $display("PASS: Ibex lifecycle, private ML-KEM round trip, 568 public writes, RMA wipe and reset");
            $finish;
        end
        line = {line[55:0],ch};
    end
    initial #200_000_000 $fatal(1,"TIMEOUT: no ML-KEM result");
endmodule
`default_nettype wire
