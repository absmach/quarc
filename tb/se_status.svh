// SPDX-License-Identifier: Apache-2.0
// Included only in the SE build of the live channel bench.
wire [63:0] requested_handle;
wire [15:0] aad_bytes, data_bytes;
wire in_aad, in_last, se_start, se_decrypt, se_abort, se_valid, se_ready;
wire [95:0] se_iv;
wire [127:0] se_tag, se_data;
logic cs_n=1, sck=0, mosi=0, status_grant=1;
logic [1:0] lifecycle_state=2;
wire eligible;
quarc_se_admission admission (
    .clk, .cold_n(por_n), .run(rst_n), .confirmed(1'b1), .boot_failed(1'b0),
    .policy_ready(1'b1), .policy_fault, .policy_state(lifecycle_state), .lifecycle_state,
    .lifecycle_fault(1'b0), .transition(1'b0), .wipe(1'b0), .cpu_alert(3'b0),
    .eligible, .fault()
);
wire miso, miso_oe;
quarc_se_status endpoint (
    .start(se_start), .decrypt(se_decrypt), .abort_op(se_abort), .rx_iv(se_iv),
    .expected_tag(se_tag), .in_data(se_data), .in_valid(se_valid), .out_ready(se_ready), .*
);

task automatic status_loop;
    integer n;
    logic [7:0] value, captured;
    repeat (12) tick();
    while ($fscanf(32'h80000000,"%d",n)==1) begin
        if (n==0) break;
        if (n<0) begin
            case (n)
                -1: status_grant=0;
                -2: lifecycle_state=0;
                -5: lifecycle_state=1;
                -6: lifecycle_state=3;
                -3: begin status_grant=1; lifecycle_state=2; end
                -4: grant=0;
                default: $fatal(1,"unknown supervisor event");
            endcase
            #1;
            if (n!=-3 && (miso_oe || se_start || se_valid || se_ready))
                $fatal(1,"withdrawal");
            repeat (12) tick();
            $display("event"); $fflush();
        end else begin
            if (n>35) $fatal(1,"SPI test size");
            cs_n=0;
            repeat (8) tick();
            $write("spi ");
            repeat (n) begin
                value=host_byte();
                for (int b=7;b>=0;b--) begin
                    mosi=value[b];
                    repeat (7) tick();
                    if (miso_oe !== (eligible && connected && status_grant))
                        $fatal(1,"SPI output enable");
                    captured[b]=miso;
                    sck=1;
                    repeat (7) tick();
                    sck=0;
                end
                $write("%02x",captured);
            end
            repeat (8) tick();
            cs_n=1;
            repeat (8) tick();
            $display(""); $fflush();
        end
    end
    if (connected || endpoint.packet!==0 || dut.core.packets.slot.tx_key!==0 ||
        dut.core.packets.slot.rx_key!==0) $fatal(1,"session residue");
    $display("PASS channel complete");
endtask
