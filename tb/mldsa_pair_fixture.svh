// SPDX-License-Identifier: Apache-2.0
    task automatic record_at(input integer id);
        if ($fseek(fd,64,0)!=0) $fatal(1,"seek");
        for (integer n=0;n<=id;n++) load_record();
    endtask
    task automatic stage(input integer id, input logic rescue);
        record_at(id);
        recovery_load_i=rescue;
        source_i=header[321:320];
        if (rescue) recovery_version_i=header[319:288];
        else version_i=header[319:288];
        load_i=1;
        tick();
        load_i=0;
        #1;
        valid_i=1;
        for (integer n=0;n<words_i;n++) begin
            if (!data_ready_o) $fatal(1,"loader");
            data_i={image[n*4+3],image[n*4+2],image[n*4+1],image[n*4]};
            if (test_id==2 && rescue && n==0) data_i ^= 1;
            last_i=n==words_i-1;
            tick();
        end
        valid_i=0;
        last_i=0;
    endtask
    task automatic authenticate(input integer id, input logic rescue, corrupt);
        record_at(id);
        while (!auth_ready_o && !fault_o) tick();
        if (fault_o || recovery_auth_o!==rescue || recovery_verified_o===rescue)
            $fatal(1,"unexpected auth phase %d",test_id);
        for (integer n=0;n<5261;n++) begin
            if (n==1952) begin
                auth_valid_i=0;
                tick();
            end
            auth_valid_i=1;
            auth_byte_i=auth[n];
            if (corrupt && n==1952) auth_byte_i ^= 1;
            auth_last_i=n==5260 || test_id==5;
            while (!auth_ready_o && !fault_o) tick();
            if (fault_o) $fatal(1,"stream");
            tick();
            if (test_id==5) n=5261;
        end
        auth_valid_i=0;
        auth_last_i=0;
    endtask
