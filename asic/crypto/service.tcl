# SPDX-License-Identifier: Apache-2.0
# Wider routing channels than the compact SE experiment. In dictionary
# order the 2 KiB memories are CPU data, three KEM buffers and two shares.
set window {4200 4900}
set large_count 37
set service_positions {}
foreach y {80 620 1160 1700} {
    foreach x {80 900 2617 3437} {lappend service_positions [list $x $y]}
}
foreach x {80 1758 3437} {lappend service_positions [list $x 2240]}
foreach columns {{900 80} {2617 3437}} {
    lappend service_positions [list [lindex $columns 0] 2240]
    foreach y {2780 3320 3860 4400} {
        foreach x $columns {lappend service_positions [list $x $y]}
    }
}
set sides {}
foreach y {2780 3320 3860 4400 1700 1160 620 80} {
    lappend sides [list 1860 $y]
}
source /src/floorplan.tcl
