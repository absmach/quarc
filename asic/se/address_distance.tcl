# SPDX-License-Identifier: Apache-2.0
read_db /work/route.odb
set block [ord::get_db_block]
# Pin-to-pin Manhattan distances, independent of routing detours.
proc address_distance {block} {
    set report [open /work/address-distance.tsv w]
    puts $report "driver\tmaster\tram\tpin\tdistance_um"
    set distances {}
    set over100 0
    set narrow 0
    set scale [$block getDbUnitsPerMicron]
    foreach buf [$block getInsts] {
        if {![regexp {^se_addr_buf_[0-9]+$} [$buf getName]]} {continue}
        if {[[$buf getMaster] getName] eq "sky130_fd_sc_hd__buf_6"} {incr narrow}
        set out [$buf findITerm X]
        lassign [$out getAvgXY] valid x y
        if {!$valid} {error "Missing output geometry at [$buf getName]"}
        set terms [[$out getNet] getITerms]
        if {[llength $terms] != 2} {error "Unexpected fanout at [$buf getName]"}
        foreach pin $terms {
            if {[$pin getIoType] eq "OUTPUT"} {continue}
            if {![regexp {^addr[01]\[[0-9]+\]$} [[$pin getMTerm] getName]]} {
                error "Unexpected load at [$buf getName]"
            }
            lassign [$pin getAvgXY] valid a b
            if {!$valid} {error "Missing address geometry at [$buf getName]"}
            set d [expr {(abs($x-$a)+abs($y-$b))/double($scale)}]
            puts $report [join [list [$buf getName] [[$buf getMaster] getName] \
                [[$pin getInst] getName] [[$pin getMTerm] getName] $d] "\t"]
            if {$d > 100} {incr over100}
            lappend distances $d
        }
    }
    close $report
    if {[llength $distances] != 470} {error "Expected 470 local address connections"}
    set distances [lsort -real $distances]
    set median [expr {([lindex $distances 234]+[lindex $distances 235])/2}]
    puts [format "470 address distances, median %.3f um, max %.3f um, %d over 100 um, %d buf_6" \
          $median [lindex $distances end] $over100 $narrow]
}
address_distance $block
