# SPDX-License-Identifier: Apache-2.0
set base /work/results/sky130hd/quarc_rot_boot/base
read_liberty flow/platforms/sky130hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib
set name sky130_sram_2kbyte_1rw1r_32x512_8
read_liberty /work/views/${name}_TT_1p8V_25C.lib
set stage [dict get {place 3_place cts 4_cts grt 5_1_grt finish 6_final} $::env(STAGE)]
read_db $base/$stage.odb
read_sdc $base/$stage.sdc
if {$stage ne "3_place"} { set_propagated_clock [all_clocks] }
source flow/platforms/sky130hd/setRC.tcl
source /src/asic/rot/sram_power.tcl
foreach rail {VDD VSS} {
    check_power_grid -net $rail
}
if {$stage eq "6_final"} {
    read_spef $base/$stage.spef
    set annotation /work/sram.annotation
    source /src/asic/rot/check_annotation.tcl
} elseif {$stage eq "5_1_grt"} {
    estimate_parasitics -global_routing
} else {
    estimate_parasitics -placement
}
report_checks -path_delay min_max -fields {slew cap input net}
report_worst_slack -max -digits 6
report_worst_slack -min -digits 6
report_check_types -max_slew -max_capacitance -violators -digits 5
