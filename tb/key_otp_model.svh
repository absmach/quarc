// SPDX-License-Identifier: Apache-2.0
// Only the array survives reset. A pulse programs a blank slot once.
// A deliberately torn pulse can deposit a subset of the requested bits.
    logic [63:0] cells [0:41];
    logic [63:0] burn_mask = '1;
    logic stall = 0;
    integer burns = 0;
    initial for (integer n=0;n<42;n++) cells[n] = 0;
    always @(posedge clk) begin
        otp_done_i <= 0;
        otp_data_i <= 0;
        if (otp_start_o) begin
            if (otp_slot_o > 41 || !otp_quiet_i || otp_done_i) $fatal(1,"OTP protocol");
            if (otp_program_o) begin
                if (!program_i || cells[otp_slot_o] !== 0 || otp_data_o == 0)
                    $fatal(1,"OTP reprogramming");
                cells[otp_slot_o] <= otp_data_o & burn_mask;
                burns <= burns + 1;
            end else otp_data_i <= cells[otp_slot_o];
            otp_done_i <= !stall;
        end
        if (!otp_program_o && otp_data_o !== 0) $fatal(1,"OTP output isolation");
    end
