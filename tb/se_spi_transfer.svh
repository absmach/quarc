// SPDX-License-Identifier: Apache-2.0
task automatic transfer(input integer n);
    logic [7:0] frame [0:5263], captured;
    if (n>5264) $fatal(1,"SPI test size");
    for (int i=0;i<n;i++) frame[i]=host_byte();
    // Idle between busy polls without simulator pipe round trips.
    if (n==3 && frame[0]==8'h10 && !connected)
        repeat (8192) tick();
    cs_n=0;
    repeat (8) tick();
    $write("spi ");
    for (int i=0;i<n;i++) begin
        for (int b=7;b>=0;b--) begin
            mosi=frame[i][b];
            repeat (7) tick();
            if (miso_oe !== expect_oe)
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
endtask
