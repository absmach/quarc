# SPDX-License-Identifier: Apache-2.0
set previous power
source /src/load.tcl
# PSM checks the grid as a whole. Require direct vias on both vertical
# sides of each SRAM ring, even if a single side would connect the pin.
set bucket [expr {10*[$block getDbUnitsPerMicron]}]
set checked 0
set minimum 1000000
foreach {terminal rail} {vccd1 VDD vssd1 VSS} {
    array unset via
    set net [$block findNet $rail]
    foreach wire [$net getSWires] {
        foreach box [$wire getWires] {
            if {![$box isVia]} {continue}
            set x [$box xMin]
            lappend via([expr {$x/$bucket}]) [list $x [$box yMin] [$box xMax] [$box yMax]]
        }
    }
    foreach inst [$block getInsts] {
        if {[[$inst getMaster] getName] ni [list $large $small]} {continue}
        set pin [$inst findITerm $terminal]
        if {$pin eq "NULL" || [$pin getNet] eq "NULL" || [[$pin getNet] getName] ne $rail} {
            error "Missing $rail at [$inst getName]"
        }
        set sides 0
        foreach geometry [$pin getGeometries] {
            lassign $geometry layer pad
            if {[$layer getName] ne "met4"} {continue}
            set hits 0
            set left [$pad xMin]
            set right [$pad xMax]
            set bottom [$pad yMin]
            set top [$pad yMax]
            for {set b [expr {$left/$bucket}]} {$b <= $right/$bucket} {incr b} {
                if {![info exists via($b)]} {continue}
                foreach coords $via($b) {
                    lassign $coords x y r t
                    if {$x >= $left && $y >= $bottom && $r <= $right && $t <= $top} {incr hits}
                }
            }
            if {!$hits} {error "No direct via at [$inst getName] $rail x=$left"}
            set minimum [expr {min($minimum,$hits)}]
            incr sides
            incr checked
        }
        if {$sides != 2} {error "Unexpected SRAM supply geometry"}
    }
}
if {![info exists ring_sides]} {set ring_sides 172}
if {$checked != $ring_sides} {error "Expected $ring_sides ring sides, found $checked"}
puts "Verified $checked SRAM supply ring sides, minimum $minimum vias per side"
