# SPDX-License-Identifier: Apache-2.0
set previous floorplan
source /src/load.tcl
insert_tiecells sky130_fd_sc_hd__conb_1/LO -prefix tie_lo_
insert_tiecells sky130_fd_sc_hd__conb_1/HI -prefix tie_hi_
source $pdk/global_connect.tcl
add_global_connection -net VDD -inst_pattern {.*} -pin_pattern {^vccd1$} -power
add_global_connection -net VSS -inst_pattern {.*} -pin_pattern {^vssd1$} -ground
global_connect
source $pdk/pdn.tcl
pdngen -failed_via_report /work/failed_vias.rpt
foreach rail {VDD VSS} {
    check_power_grid -net $rail -floorplanning -error_file /work/$rail.err
}
write_db /work/power.odb
