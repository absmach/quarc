// SPDX-License-Identifier: CERN-OHL-P-2.0
// Exclusive use of the existing processor RAM port while Ibex is reset.
`timescale 1ns/1ps
`default_nettype none
module quarc_se_ram #(parameter bit Compact = 0) (
    input wire clk, rst_n, por_n, hold,
    output wire clean, fault,
    input wire req, we,
    input wire [3:0] be,
    input wire [31:0] addr, wdata,
    output wire rvalid,
    output wire [31:0] rdata
);
    localparam integer Bits = Compact ? 12 : 13;
    typedef enum logic [2:0] {Write, Read, Last, Done, Failed} phase_t;
    phase_t phase;
    logic [Bits-1:0] index;
    wire checking = (phase == Read && |index) || phase == Last;
    wire issue = phase == Write || phase == Read;
    wire [31:0] result;
    wire valid;
    wire [31:0] offset = {{(30-Bits){1'b0}},index,2'b00};
    data_ram #(.Compact(Compact)) ram (
        .clk, .rst_n(hold ? por_n : rst_n),
        .req(hold ? por_n && issue : rst_n && req),
        .we(hold ? phase == Write : we),
        .be(hold ? 4'hf : be), .addr(hold ? offset : addr),
        .wdata(hold ? 32'b0 : wdata), .rvalid(valid), .rdata(result)
    );
    assign rvalid = !hold && rst_n && valid;
    assign rdata = rvalid ? result : 0;
    assign clean = hold && por_n && phase == Done;
    assign fault = por_n && phase == Failed;

    always_ff @(posedge clk) begin
        if (!por_n) begin
            phase <= Write;
            index <= 0;
        end else if (phase == Failed) phase <= Failed;
        else if (!hold) begin
            phase <= Write;
            index <= 0;
        end else if (checking && (!valid || |result)) phase <= Failed;
        else case (phase)
            Write, Read: begin
                index <= index + 1'b1;
                if (&index) begin
                    if (phase == Write) phase <= Read;
                    else phase <= Last;
                end
            end
            Last: phase <= Done;
            Done: ;
            default: phase <= Failed;
        endcase
    end
endmodule
`default_nettype wire
