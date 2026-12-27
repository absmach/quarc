# SPDX-License-Identifier: Apache-2.0
# Keep the visual tied to the placed database, including the actual cell sizes.
set out [open /work/$::env(STAGE)-cells.tsv w]
puts $out "master\tx_um\ty_um\twidth_um\theight_um"
set units [expr {double([$block getDbUnitsPerMicron])}]
foreach inst [$block getInsts] {
    set name [[$inst getMaster] getName]
    if {$name in [list $large $small]} {continue}
    if {![$inst isPlaced]} {error "Unplaced instance [$inst getName]"}
    set rect [$inst getBBox]
    puts $out [format "%s\t%.3f\t%.3f\t%.3f\t%.3f" $name \
        [expr {[$rect xMin]/$units}] [expr {[$rect yMin]/$units}] \
        [expr {[$rect getDX]/$units}] [expr {[$rect getDY]/$units}]]
}
close $out
