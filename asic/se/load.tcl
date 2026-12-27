# SPDX-License-Identifier: Apache-2.0
set pdk flow/platforms/sky130hd
read_liberty $pdk/lib/sky130_fd_sc_hd__tt_025C_1v80.lib
set large sky130_sram_2kbyte_1rw1r_32x512_8
set small sky130_sram_1kbyte_1rw1r_32x256_8
foreach {path name} [list /large $large /small $small] {
    read_liberty $path/${name}_TT_1p8V_25C.lib
}
read_db /work/$previous.odb
set block [ord::get_db_block]
source $pdk/setRC.tcl
set_routing_layers -signal met1-met5 -clock met3-met5
source /src/se.sdc
# The SKY130 HD platform excludes probe buffers and power-domain cells.
set_dont_use {sky130_fd_sc_hd__probe* sky130_fd_sc_hd__lpflow*}
