// SPDX-License-Identifier: Apache-2.0
    // Independent pin model. Each complete data byte survives power cuts.
    logic [7:0] mem[0:48],opcode,shift;
    logic [15:0] base;
    logic wel=1,deny=0,drop_write=0;
    integer bits=0;
    // Four clocks deselected between commands: 160 ns in these 25 MHz benches.
    realtime released = 0;
    always @(posedge cs_n) released = $realtime;
    always @(negedge cs_n) if (por && $realtime - released < 159.0) $fatal(1,"deselect time");
    always @(negedge cs_n) begin
        if (sck!==0) $fatal(1,"SPI mode");
        bits=0; base=0; opcode=0;
    end
    always @(posedge sck) if (!cs_n) begin
        shift={shift[6:0],mosi};
        bits=bits+1;
        if (bits==8) opcode=shift;
        if (bits==16) base[15:8]=shift;
        if (bits==24) begin
            base[7:0]=shift;
`ifdef POLICY_COUNTER
            if (base==48) $fatal(1,"external selector access");
`endif
            if (base>48 || base%8!=0) $fatal(1,"address");
        end
        if (bits>24 && bits%8==0 && opcode==2) begin
            if (!wel) $fatal(1,"write without enable");
            if (!drop_write) mem[int'(base)+(bits-32)/8]=shift;
        end
    end
    always @(negedge sck) if (!cs_n) begin
        miso=0;
        if (opcode==5 && bits==14) miso=wel;
        if (opcode==3 && bits>=24 && bits<(base==48 ? 32 : 72))
            miso=mem[int'(base)+(bits-24)/8][7-bits%8];
    end
    always @(posedge cs_n) if (por) begin
        case (opcode)
            4,6: begin
                if (bits!=8) $fatal(1,"enable length");
                wel=(opcode==6 && !deny);
            end
            5: if (bits!=16) $fatal(1,"status length");
            2,3: begin
                if (bits!=(base==48 ? 32 : 72)) $fatal(1,"transfer length");
                if (opcode==2) wel=0;
            end
            default: $fatal(1,"opcode");
        endcase
    end
