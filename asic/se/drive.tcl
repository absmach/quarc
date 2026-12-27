# SPDX-License-Identifier: Apache-2.0
# Isolate each switching SRAM address pin from its shared distribution net.
# Retain the horizontal-only placement for the two historical experiments.
proc buffer_addresses {block large small} {
    set edge_mode [expr {$::env(SE_LAYOUT) eq "edges"}]
    set narrow [[ord::get_db] findMaster sky130_fd_sc_hd__buf_6]
    set normal [[ord::get_db] findMaster sky130_fd_sc_hd__buf_12]
    set offset [expr {9 * [$block getDbUnitsPerMicron]}]
    set core [$block getCoreArea]
    set count 0
    foreach ram [$block getInsts] {
        if {[[$ram getMaster] getName] ni [list $large $small]} {continue}
        set box [$ram getBBox]
        foreach pin [$ram getITerms] {
            if {![regexp {^addr[01]\[[0-9]+\]$} [[$pin getMTerm] getName]]} {continue}
            set net [$pin getNet]
            set drivers {}
            foreach term [$net getITerms] {
                if {[$term getIoType] eq "OUTPUT"} {
                    lappend drivers [[[$term getInst] getMaster] getName]
                }
            }
            if {[llength $drivers] != 1} {error "Unexpected drivers on [$net getName]"}
            if {[lindex $drivers 0] eq "sky130_fd_sc_hd__conb_1"} {continue}
            lassign [$pin getAvgXY] valid x y
            if {!$valid} {error "Missing address pin geometry"}
            set master $normal
            set left [expr {$x - [$box xMin]}]
            set right [expr {[$box xMax] - $x}]
            set bottom [expr {$y - [$box yMin]}]
            set top [expr {[$box yMax] - $y}]
            if {$edge_mode && min($left,$right) < min($bottom,$top)} {
                set x [expr {$left < $right ? [$box xMin] - $offset : [$box xMax] + $offset}]
                # The outermost row fragments are only 4.60 and 5.06 um wide.
                if {$x - [$normal getWidth]/2 < [$core xMin] ||
                    $x + [$normal getWidth]/2 > [$core xMax]} {
                    set master $narrow
                    set x [expr {$left < $right ? [$core xMin] + [$master getWidth]/2 :
                                                   [$core xMax] - [$master getWidth]/2}]
                }
            } else {
                set y [expr {$bottom < $top ? [$box yMin] - $offset : [$box yMax] + $offset}]
            }
            set name se_addr_buf_[incr count]
            set buf [odb::dbInst_create $block $master $name]
            set local [odb::dbNet_create $block ${name}_out]
            $pin disconnect
            $pin connect $local
            [$buf findITerm A] connect $net
            [$buf findITerm X] connect $local
            $buf setLocation [expr {$x - [$master getWidth]/2}] [expr {$y - [$master getHeight]/2}]
            $buf setPlacementStatus PLACED
        }
    }
    # 32 single-port banks, three dual-port 512-word and eight 256-word banks.
    if {$count != 32*9 + 3*18 + 8*16} {error "Unexpected active address count: $count"}
    puts "Inserted $count local SRAM address buffers"
}
buffer_addresses $block $large $small
