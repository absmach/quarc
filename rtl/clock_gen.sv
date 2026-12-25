// clock_gen.sv - system clock for the ULX3S (ECP5): 25 MHz in, 15 MHz out
//
// The SoC reaches 19 to 21 MHz on this FPGA, depending on placement. 15 MHz
// leaves a margin, so that small changes do not break timing. In simulation the
// input is passed through and the testbenches drive 15 MHz themselves. Replace
// this module for a chip.

`default_nettype none
`timescale 1ns/1ps

module clock_gen (
    input  wire  clk_in,
    output logic clk,
    output logic locked      // asynchronous; clk is stable while high
);

`ifdef QUARC_SIM
    assign clk    = clk_in;
    assign locked = 1'b1;
`else
    // Settings from ecppll -i 25 -o 15 (VCO at 600 MHz)
    (* FREQUENCY_PIN_CLKI="25" *)
    (* FREQUENCY_PIN_CLKOP="15" *)
    (* ICP_CURRENT="12" *) (* LPF_RESISTOR="8" *)
    (* MFG_ENABLE_FILTEROPAMP="1" *) (* MFG_GMCREF_SEL="2" *)
    EHXPLLL #(
        .PLLRST_ENA("DISABLED"),
        .INTFB_WAKE("DISABLED"),
        .STDBY_ENABLE("DISABLED"),
        .DPHASE_SOURCE("DISABLED"),
        .OUTDIVIDER_MUXA("DIVA"),
        .OUTDIVIDER_MUXB("DIVB"),
        .OUTDIVIDER_MUXC("DIVC"),
        .OUTDIVIDER_MUXD("DIVD"),
        .CLKI_DIV(5),
        .CLKOP_ENABLE("ENABLED"),
        .CLKOP_DIV(40),
        .CLKOP_CPHASE(19),
        .CLKOP_FPHASE(0),
        .FEEDBK_PATH("CLKOP"),
        .CLKFB_DIV(3)
    ) u_pll (
        .RST(1'b0), .STDBY(1'b0),
        .CLKI(clk_in), .CLKOP(clk), .CLKFB(clk), .CLKINTFB(),
        .CLKOS(), .CLKOS2(), .CLKOS3(),
        .PHASESEL0(1'b0), .PHASESEL1(1'b0), .PHASEDIR(1'b1),
        .PHASESTEP(1'b1), .PHASELOADREG(1'b1), .PLLWAKESYNC(1'b0),
        .ENCLKOP(1'b0), .ENCLKOS(1'b0), .ENCLKOS2(1'b0), .ENCLKOS3(1'b0),
        .LOCK(locked), .INTLOCK(), .REFCLK()
    );
`endif

endmodule

`default_nettype wire
