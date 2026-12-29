// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_rot_maintenance;
    logic clk_i=0, cold_ni=0, rst_ni=0, abort_i=0;
    logic isolated, sensed, ack, freeze, media_error, idle;
    logic [2:0] writes;
    logic [1:0] verdict;
    wire [2:0] forwarded;
    wire capture, grant, protected_media;
    logic [31:0] attempt, epoch, minimum;
    logic [255:0] primary, backup;
    logic [1:0] mask;
    wire [1:0] target;
    wire ready, done, fault, isolate, enable, launch, success, failed, req;
    wire [255:0] signer;
    wire [31:0] recovery;
    wire [4:0] op;
    always #5 clk_i=!clk_i;
    quarc_rot_freeze guard (
        .clk_i,.cold_ni,.rst_ni,.abort_i,.freeze_i(freeze),.media_idle_i(idle),
        .media_error_i(media_error),.media_epoch_i(epoch),.write_i(writes),.write_o(forwarded),
        .verified_retire_i(verdict),.done_i(success),.fault_i(failed),
        .protected_o(protected_media),.capture_o(capture),.grant_o(grant),
        .failed_o(),.retire_o(target)
    );
    quarc_rot_maintenance supervisor (
        .clk_i,.cold_ni,.rst_ni,.abort_i,.capture_i(capture),.grant_i(grant),
        .isolated_i(isolated),.protected_i(protected_media),.attempt_i(attempt),
        .media_epoch_i(epoch),.retire_i(target),.policy_valid_i(1'b1),
        .lifecycle_i(2'd2),.floor_i(minimum),.confirmed_floor_i(32'd5),
        .pair_signer_i(256'd7),.pair_attempt_i(32'd3),.pair_recovery_version_i(32'd6),
        .sense_valid_i(sensed),.sense_error_i(1'b0),.sealed_i(1'b1),
        .primary_i(primary),.backup_i(backup),.revoked_i(mask),
        .storage_ready_i(ready),.storage_done_i(done),.storage_fault_i(fault),
        .isolate_o(isolate),.enable_o(enable),.start_o(launch),.done_o(success),.fault_o(failed),
        .signer_o(signer),.recovery_version_o(recovery)
    );
    quarc_rot_storage storage (
        .clk_i,.cold_ni,.rst_ni(enable),.abort_i,
        .request_i(3'd4),.isolated_i(isolated),.factory_grant_i(1'b0),
        .prerequisites_ok_i(1'b0),.retire_grant_i(enable),.start_i(launch),
        .new_primary_i(256'd0),.new_backup_i(256'd0),.retire_i(target),
        .policy_valid_i(1'b1),.lifecycle_i(2'd2),.floor_i(minimum),
        .release_ok_i(enable),.recovery_ok_i(enable),.signer_i(signer),.recovery_signer_i(signer),
        .release_version_i(minimum),.recovery_version_i(recovery),
        .sense_req_o(req),.sense_valid_i(sensed),.sense_error_i(1'b0),
        .sealed_i(1'b1),.primary_i(primary),.backup_i(backup),.revoked_i(mask),.program_ack_i(ack),
        .program_o(op),.data_o(),.ready_o(ready),.done_o(done),.fault_o(fault),
        .trust_valid_o(),.key_allowed_o(),.recovery_key_allowed_o()
    );
    task automatic tick;
        @(negedge clk_i);
    endtask
    initial begin
        for (integer n=0;n<=16;n++) begin
            cold_ni=0; rst_ni=0; abort_i=0; verdict=0; freeze=0; isolated=0;
            media_error=0; idle=1; writes=0; sensed=1; ack=0; attempt=3; epoch=9; minimum=5;
            primary=7; backup=11; mask=0;
            tick(); cold_ni=1; rst_ni=1; tick();
            writes=1; #1;
            if (forwarded!==1) $fatal(1,"open media");
            writes=0; freeze=1; tick(); freeze=0;
            if (n==1) attempt=4;
            verdict=n==2 ? 1 : 2; tick(); verdict=0;
            if (n==1 || n==2) begin
                if (!failed || enable) $fatal(1,"bad evidence accepted");
            end else begin
                if (!isolate || enable) $fatal(1,"isolation");
                isolated=1; tick();
                if (enable) $fatal(1,"stale sense");
                sensed=0; repeat(4) tick();
                if (!req) $fatal(1,"fresh sense");
                if (n==3) backup=13;
                sensed=1; tick();
                if (n==3) begin
                    if (!failed || launch) $fatal(1,"substituted anchor");
                end else begin
                    if (!launch) $fatal(1,"launch");
                    tick();
                    if (op!==16) $fatal(1,"expected backup retirement");
                    ack=1;
                    case (n)
                        4: media_error=1;
                        5: minimum=6;
                        6: epoch=10;
                        7: idle=0;
                        8: isolated=0;
                        9: attempt=4;
                        10: verdict=1;
                        11: abort_i=1;
                        12: rst_ni=0;
                        14,15,16: writes=3'b001 << (n-14);
                        default: ;
                    endcase
                    #1;
                    if (forwarded!==0 || (n>=4 && n!=13 && op!==0)) $fatal(1,"unsafe pulse %d",n);
                    tick(); ack=0; mask=2;
                    if (n==13) epoch=10;
                    tick();
                    if (success!==(n==0)) $fatal(1,"readback %d",n);
                    if (n!=0 && n!=11 && n!=12 && !failed) $fatal(1,"no fault %d",n);
                end
            end
            rst_ni=1; abort_i=0; verdict=2; repeat(3) tick();
            if ({enable,launch,success,op,signer,recovery} !== 0) $fatal(1,"replay %d",n);
        end
        $display("PASS retirement supervisor and storage (17 cases)");
        $finish;
    end
endmodule
`default_nettype wire
