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
wire se_begin, se_close, se_pk_ready, se_ct_valid, se_proof_valid;
wire se_response_ready, se_finish_ready, se_confirm_valid;
wire [255:0] se_peer;
wire [31:0] se_ct_word;
wire [7:0] se_proof_byte;
wire [127:0] se_confirm_tag;
quarc_se_status endpoint (
    .negotiation_grant(grant),
    .begin_exchange(se_begin), .peer(se_peer), .close_session(se_close),
    .pk_ready(se_pk_ready), .ct_valid(se_ct_valid), .ct_word(se_ct_word),
    .proof_valid(se_proof_valid), .proof_byte(se_proof_byte),
    .response_ready(se_response_ready), .finish_ready(se_finish_ready),
    .confirm_valid(se_confirm_valid), .confirm_tag(se_confirm_tag),
    .start(se_start), .decrypt(se_decrypt), .abort_op(se_abort), .rx_iv(se_iv),
    .expected_tag(se_tag), .in_data(se_data), .in_valid(se_valid), .out_ready(se_ready), .*
);

wire expect_oe = eligible && grant && (!connected || status_grant);
`include "tb/se_spi_transfer.svh"
task automatic status_loop;
    integer n;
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
            transfer(n);
        end
    end
    if (connected || endpoint.packet!==0 || dut.core.packets.slot.tx_key!==0 ||
        dut.core.packets.slot.rx_key!==0) $fatal(1,"session residue");
    $display("PASS channel complete");
endtask
