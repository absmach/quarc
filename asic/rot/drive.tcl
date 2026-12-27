# SPDX-License-Identifier: Apache-2.0
# The long comparison net for image bit 207 failed slow/cold load and slew
# after extraction. Match by function and connectivity, not synthesis ID.
set block [ord::get_db_block]
set bit_net [$block findNet {image\[207\]}]
if {$bit_net eq "NULL"} { error "Review image comparator mapping" }
set drivers {}
foreach pin [$bit_net getITerms] {
    set inst [$pin getInst]
    if {[[$inst getMaster] getName] eq "sky130_fd_sc_hd__xor2_1"} {
        lappend drivers [$inst getName]
    }
}
if {[llength $drivers] != 1} { error "Review image comparator driver: $drivers" }
set driver [lindex $drivers 0]
puts "Upsizing comparator driver $driver"
global_route -start_incremental
replace_cell $driver sky130_fd_sc_hd__xor2_2
detailed_placement -quiet
check_placement -placeable -verbose
global_route -end_incremental
