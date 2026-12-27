# SPDX-License-Identifier: Apache-2.0
# Export physical pin locations from the routed design for GDS comparison.
read_db /work/results/sky130hd/quarc_rot_boot/base/6_final.odb
set block [ord::get_db_block]
if {[$block getDbUnitsPerMicron] != 1000} { error "Expected nm database units" }
set file [open /work/metal_pins.tsv w]
proc emit_pin {name pin layer rect} {
    global file
    if {[$layer getName] ni {li1 met1 met2 met3 met4 met5}} {return}
    set x [expr {([$rect xMin] + [$rect xMax]) / 2}]
    set y [expr {([$rect yMin] + [$rect yMax]) / 2}]
    puts $file "$name\t$pin\t[$layer getName]\t$x\t$y"
}
# SKY130 HD conb_1 CDL ties LO to VGND and HI to VPWR through zero ohms.
set ties [dict create]
foreach inst [$block getInsts] {
    if {[[$inst getMaster] getName] ne "sky130_fd_sc_hd__conb_1"} {continue}
    foreach {out supply} {LO VGND HI VPWR} {
        set signal [[$inst findITerm $out] getNet]
        if {$signal eq "NULL"} {continue}
        set rail [[$inst findITerm $supply] getNet]
        dict set ties [$signal getName] [$rail getName]
    }
}
foreach net [$block getNets] {
    set name [$net getName]
    if {[dict exists $ties $name]} {set name [dict get $ties $name]}
    foreach pin [$net getITerms] {
        set inst [$pin getInst]
        if {[$net getSigType] in {POWER GROUND} && [$inst getName] ne "u_image.u_storage.u_sram"} {continue}
        foreach geometry [$pin getGeometries] {
            lassign $geometry layer rect
            emit_pin $name "[$inst getName]/[[$pin getMTerm] getName]" $layer $rect
        }
    }
    foreach port [$net getBTerms] {
        foreach pin [$port getBPins] {
            foreach box [$pin getBoxes] {
                emit_pin $name "PORT/[$port getName]" [$box getTechLayer] $box
            }
        }
    }
}
close $file
