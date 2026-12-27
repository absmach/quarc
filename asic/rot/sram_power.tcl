# SPDX-License-Identifier: Apache-2.0
set block [ord::get_db_block]
set ram [$block findInst u_image.u_storage.u_sram]
if {$ram eq "NULL" || [[$ram getMaster] getName] ne "sky130_sram_2kbyte_1rw1r_32x512_8"} {
    error "Expected one staging SRAM"
}
foreach {terminal rail} {vccd1 VDD vssd1 VSS} {
    set pin [$ram findITerm $terminal]
    if {$pin eq "NULL" || [$pin getNet] eq "NULL" || [[$pin getNet] getName] ne $rail} {
        error "Missing SRAM supply $rail"
    }
    # Require direct connections on both vertical sides of each ring.
    set sides 0
    foreach geometry [$pin getGeometries] {
        lassign $geometry layer pad
        if {[$layer getName] ne "met4"} { continue }
        set hits 0
        foreach wire [[$pin getNet] getSWires] {
            foreach box [$wire getWires] {
                if {![$box isVia]} { continue }
                if {[$box xMin] >= [$pad xMin] && [$box xMax] <= [$pad xMax] &&
                    [$box yMin] >= [$pad yMin] && [$box yMax] <= [$pad yMax]} {
                    incr hits
                }
            }
        }
        if {!$hits} { error "Disconnected $rail ring at x=[$pad xMin]" }
        puts "SRAM $rail vias at x=[$pad xMin] DBU: $hits"
        incr sides
    }
    if {$sides != 2} { error "Unexpected $rail supply ring" }
}
foreach rail {VDD VSS} {
    check_power_grid -net $rail -floorplanning
}
