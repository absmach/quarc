// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_managed_sign_shared;
    tb_managed_sign #(.SharedXof(1)) test();
endmodule
`default_nettype wire
