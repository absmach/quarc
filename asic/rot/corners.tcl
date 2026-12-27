# SPDX-License-Identifier: Apache-2.0
# Independent post-route replay with one Liberty file and the extracted wires.
set design /work/results/sky130hd/$::env(ROT_TOP)/base/6_final
read_liberty $::env(LIBERTY)
read_db $design.odb
read_sdc $design.sdc
read_spef $design.spef
set annotation /work/corners/$::env(CORNER).annotation
report_parasitic_annotation -report_unannotated > $annotation
set fd [open $annotation r]
set lines [split [read $fd] "\n"]
close $fd
set block [ord::get_db_block]
set unused 0
foreach line $lines {
    if {[regexp {^Found ([0-9]+) unannotated drivers} $line -> n]} {
        set missing $n
    } elseif {[regexp {^Found ([0-9]+) partially unannotated drivers} $line -> n]} {
        set partial $n
    } elseif {[string trim $line] ne ""} {
        set name [string trim $line]
        set pin [$block findITerm $name]
        if {$pin eq "NULL"} { error "Cannot resolve unannotated driver $name" }
        set net [$pin getNet]
        if {$net ne "NULL" && ([$net getITermCount] > 1 || [$net getBTermCount] > 0)} {
            error "Unannotated driver with sinks: $name"
        }
        incr unused
    }
}
if {$missing != $unused || $partial != 0} { error "Incomplete parasitics" }
puts "Unused outputs without parasitics: $unused"
check_setup -verbose
report_units
foreach mode {max min} {
    report_worst_slack -$mode -digits 6
    report_tns -$mode -digits 6
    report_checks -path_delay $mode -format full_clock_expanded -digits 6
}
report_check_types -max_slew -max_capacitance -violators -digits 6
