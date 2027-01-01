// SPDX-License-Identifier: Apache-2.0
// Pin-level NOR model. A is the first journal word after both banks.
`timescale 1ns/1ps
`default_nettype none
module rot_nor_device #(parameter integer A=4096, parameter real Deselect=159.0) (
    input wire cold, abort_read, cs, sck, mosi,
    output logic miso
);
    logic [31:0] mem[0:A+2047], answer;
    logic [63:0] bits;
    logic [7:0] opcode;
    integer n, index, busy=0, cut=0, event_seen=0;
    logic wel=0, refuse=0, stuck=0, drop=0, abort_cut=0;
    // Four clocks deselected between commands: 160 ns in these 25 MHz benches.
    realtime released = 0;
    always @(posedge cs) released = $realtime;
    always @(negedge cs) if (cold && $realtime - released < Deselect) $fatal(1,"deselect time");
    always @(negedge cs) begin
        bits=0; n=0; answer=0; opcode=0;
    end
    always @(posedge sck) if (!cs) begin
        bits={bits[62:0],mosi}; n=n+1;
        if (n==8) begin
            opcode=bits[7:0];
            if (opcode==5) answer={6'd0,wel,stuck || busy!=0,24'd0};
            else if (busy!=0) $fatal(1,"command while busy");
        end
        if (n==32 && opcode!=5) begin
            if (bits[23:0]<24'h100000 || bits[23:0]>=(24'h100000+4*(A+2048)) || bits[1:0]!=0)
                $fatal(1,"bad byte address %h",bits[23:0]);
            index=(bits[23:0]-24'h100000)/4;
            if (opcode==3) answer=mem[index];
        end
    end
    always @(negedge sck) if (!cs) begin
        miso=answer[31]; answer=answer<<1;
    end
    // Revocation and abort can deselect at any bit. The part discards an
    // incomplete command, but programs every whole data byte it received.
    wire whole = (opcode==5 && n==16) || (opcode==6 && n==8) || (opcode==8'h20 && n==32) ||
                 ((opcode==2 || opcode==3) && n==64);
    always @(posedge cs) if (cold && !stuck && abort_cut && !whole) begin
        if (opcode==2 && n>=40 && n%8==0 && wel) begin
            wel=0; busy=2;
            mem[index] &= (bits[31:0] << (64-n)) | ((32'd1 << (64-n)) - 32'd1);
        end
    end else if (cold && !stuck) begin
        case (opcode)
            5: begin
                if (n!=16) $fatal(1,"status length");
                if (busy>0) busy=busy-1;
            end
            6: begin
                if (n!=8) $fatal(1,"enable length");
                wel=!refuse;
            end
            // Policy failure can deassert CS while reading the journal.
            3: if (n!=64 && !(abort_read && n>=8 && n<64))
                $fatal(1,"read length %0d, abort=%b",n,abort_read);
            8'h20, 2: begin
                if (!wel) $fatal(1,"missing write enable");
                wel=0; busy=2;
                if (opcode==8'h20) begin
                    if (n!=32 || index%1024!=0) $fatal(1,"erase alignment");
                    if (index>=A && (cut==1 || cut==2)) begin
                        if (cut==1) mem[index] |= 32'h55555555;
                        else mem[index]='1;
                        event_seen=1;
                    end else for (integer j=0;j<1024;j++) mem[index+j]='1;
                end else begin
                    if (n!=64) $fatal(1,"program length");
                    if (index>=A && cut>=3) begin
                        mem[index] &= bits[31:0] | (cut==3 ? 32'haaaaaaaa : 32'd0);
                        event_seen=1;
                    end else if (!drop) mem[index] &= bits[31:0];
                end
            end
            default: $fatal(1,"unknown opcode %h",opcode);
        endcase
    end
endmodule
`default_nettype wire
