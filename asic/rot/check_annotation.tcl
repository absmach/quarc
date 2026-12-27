# SPDX-License-Identifier: Apache-2.0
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
