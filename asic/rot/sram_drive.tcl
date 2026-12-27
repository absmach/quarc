# SPDX-License-Identifier: Apache-2.0
# Meet the SRAM's 40 ps address transition constraint. Select buffers by
# connectivity and refuse an unexpected driver or extra load.
set ram [[ord::get_db_block] findInst u_image.u_storage.u_sram]
for {set bit 0} {$bit < 9} {incr bit} {
    set pin [$ram findITerm [format {addr0[%d]} $bit]]
    set net [$pin getNet]
    if {[llength [$net getITerms]] != 2 || [llength [$net getBTerms]]} {
        error "Unexpected SRAM address fanout on [$net getName]"
    }
    foreach term [$net getITerms] {
        set inst [$term getInst]
        if {$inst eq $ram} { continue }
        set driver [[$inst getMaster] getName]
        if {[$term getIoType] ne "OUTPUT" ||
            $driver ni {sky130_fd_sc_hd__clkdlybuf4s50_1 sky130_fd_sc_hd__buf_1}} {
            error "Review SRAM address driver $driver"
        }
        replace_cell [$inst getName] sky130_fd_sc_hd__buf_12
        # The second bottom-edge driver was displaced by adjacent logic.
        if {$bit == 1} {
            lassign [$pin getAvgXY] valid x y
            if {!$valid} { error "Missing SRAM address pin location" }
            $inst setLocation [expr {$x - 2940}] [expr {$y - 6760}]
        }
    }
}
detailed_placement -quiet
check_placement -placeable -verbose
estimate_parasitics -placement
