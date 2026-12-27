# SPDX-License-Identifier: Apache-2.0
# Cross-check separate timing runs with the same SPEF bound to every scene.
set design /work/results/sky130hd/$::env(ROT_TOP)/base/6_final
set fd [open /src/asic/rot/corners.sha256 r]
set scenes {}
while {[gets $fd line] >= 0} {
    lassign $line hash filename
    set file /work/corners/$filename
    set scene [file rootname $filename]
    read_liberty $file
    define_scene $scene -liberty $file
    lappend scenes $scene
}
close $fd
set_scene sky130_fd_sc_hd__tt_025C_1v80
read_db $design.odb
if {[info exists ::env(SWEEP_MHZ)]} {
    # Change only the period. Retain the original absolute I/O budgets.
    set mhz $::env(SWEEP_MHZ)
    set in [open $design.sdc r]
    set sdc [read $in]
    close $in
    set period [format %.6f [expr {1000.0 / $mhz}]]
    if {[regsub -all {create_clock -name core -period 40\.0000 } $sdc "create_clock -name core -period $period " sdc] != 1} {
        error "Expected one 25 MHz clock"
    }
    set out [open /work/sweep/$mhz.sdc w]
    puts -nonewline $out $sdc
    close $out
    read_sdc /work/sweep/$mhz.sdc
} else {
    read_sdc $design.sdc
}
foreach scene $scenes {
    read_spef -scene $scene $design.spef
}
report_worst_slack -max -digits 6
report_worst_slack -min -digits 6
report_check_types -max_slew -max_capacitance -violators
