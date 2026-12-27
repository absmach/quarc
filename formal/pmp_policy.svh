// SPDX-License-Identifier: Apache-2.0
    // Packed lock, address mode, execute, write, read. Inactive slots locked.
    localparam [95:0] Config = {6'h3d,6'h3b,6'h3b,6'h38,6'h3b,6'h3b,{10{6'h20}}};
    // CSR pmpaddr values with the two trailing zero bits supplied by Ibex.
    localparam [543:0] Regions = {
        34'h000003ffc, 34'h000015ffc, 34'h000019ffc,
        34'h0000207fc, 34'h0100007fc, 34'h0200007fc, 340'b0
    };
