# SPDX-License-Identifier: Apache-2.0
# Two long nets missed the slow/cold transition limits after extraction.
# Require the reviewed driver type and all sinks before resizing.
set block [ord::get_db_block]
set repairs {
    {_06904_ a32oi_1 a32oi_2 {_06912_/B _06916_/B _07701_/A}}
    {_11993_ o21ai_0 o21ai_2 {wire1898/A}}
}
global_route -start_incremental
foreach repair $repairs {
    lassign $repair driver original replacement sinks
    set inst [$block findInst $driver]
    if {$inst eq "NULL" || [[$inst getMaster] getName] ne "sky130_fd_sc_hd__$original"} {
        error "Review managed driver $driver"
    }
    set net [[$block findITerm $driver/Y] getNet]
    if {[$net getITermCount] != [llength $sinks] + 1 || [$net getBTermCount] != 0} {
        error "Unexpected fanout on $driver"
    }
    foreach sink $sinks {
        set pin [$block findITerm $sink]
        if {$pin eq "NULL" || [[$pin getNet] getId] != [$net getId]} {
            error "Unexpected connectivity at $sink"
        }
    }
    puts "Upsizing $driver from $original to $replacement"
    replace_cell $driver sky130_fd_sc_hd__$replacement
}
detailed_placement -quiet
check_placement -placeable -verbose
global_route -end_incremental
