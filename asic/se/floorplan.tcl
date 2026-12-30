# SPDX-License-Identifier: Apache-2.0
# Exploratory user window only. There is no pad ring or power grid here.
set pdk flow/platforms/sky130hd
read_lef $pdk/lef/sky130_fd_sc_hd.tlef
read_lef $pdk/lef/sky130_fd_sc_hd_merged.lef
read_liberty $pdk/lib/sky130_fd_sc_hd__tt_025C_1v80.lib
set large sky130_sram_2kbyte_1rw1r_32x512_8
set small sky130_sram_1kbyte_1rw1r_32x256_8
foreach {path name} [list /large $large /small $small] {
    read_lef $path/$name.lef
    read_liberty $path/${name}_TT_1p8V_25C.lib
}
read_verilog /work/digital.v
link_design quarc_top
if {![info exists window]} {set window {3540 4230}}
lassign $window width height
initialize_floorplan -die_area [list 0 0 $width $height] \
    -core_area [list 10 10 [expr {$width-10}] [expr {$height-10}]] -site unithd
source $pdk/make_tracks.tcl
set block [ord::get_db_block]
set scale [$block getDbUnitsPerMicron]
set cells 0.0
set macros 0.0
set banks($large) {}
set banks($small) {}
foreach inst [$block getInsts] {
    set master [$inst getMaster]
    set area [expr {double([$master getWidth]) * [$master getHeight] / ($scale * $scale)}]
    set name [$master getName]
    if {[info exists banks($name)]} {
        lappend banks($name) [$inst getName]
        set macros [expr {$macros + $area}]
    } else {
        if {$area <= 0} {error "Unknown master $name"}
        set cells [expr {$cells + $area}]
    }
}
if {![info exists large_count]} {set large_count 35}
if {[llength $banks($large)] != $large_count || [llength $banks($small)] != 8} {
    error "Unexpected SRAM population"
}
# Dictionary order gives 16 CPU banks, three KEM buffers, then both shares.
set positions {}
set channels [expr {[info exists ::env(SE_LAYOUT)] && $::env(SE_LAYOUT) eq "channels"}]
if {[info exists service_positions]} {
    set positions $service_positions
} elseif {$channels} {
    # Mirror the CPU banks so the primary ports face the central logic.
    foreach y {20 490 960 1430} {
        foreach x {20 744 2113 2836} {lappend positions [list $x $y]}
    }
    foreach x {20 2113 2836} {lappend positions [list $x 1900]}
    foreach columns {{20 744} {2113 2836}} {
        foreach y {2370 2840 3310 3780} {
            foreach x $columns {lappend positions [list $x $y]}
        }
    }
    set sides {{1530 1430} {1530 2370} {1530 3310} {1530 2840} {1530 3780}
               {1530 960} {1530 20} {1530 490}}
} else {
    foreach y {20 464 908} {
        foreach x {20 724 1428 2132 2836} {lappend positions [list $x $y]}
    }
    set upper {2461 2905 3349 3793}
    foreach y $upper {lappend positions [list 1428 $y]}
    foreach columns {{20 724} {2132 2836}} {
        foreach y $upper {
            foreach x $columns {lappend positions [list $x $y]}
        }
    }
    # Accumulator, two private transforms per domain, vector tail, CPU transform.
    set sides {{524 1416} {20 1926} {524 1926} {2536 1926} {3040 1926}
               {2536 1416} {20 1416} {3040 1416}}
}
if {[llength $positions] != $large_count || [llength $sides] != 8} {error "Missing macro locations"}
set boxes {}
set out [open /work/macros.tsv w]
puts $out "instance\tx_um\ty_um\twidth_um\theight_um"
foreach {type slots} [list $large $positions $small $sides] {
    foreach name [lsort -dictionary $banks($type)] pos $slots {
        set orient [expr {$channels && [lindex $pos 1] < 1900 ? "MX" : "R0"}]
        place_macro -macro_name $name -location $pos -orientation $orient -exact
        set inst [$block findInst $name]
        set rect [$inst getBBox]
        set x [expr {double([$rect xMin]) / $scale}]
        set y [expr {double([$rect yMin]) / $scale}]
        set r [expr {double([$rect xMax]) / $scale}]
        set t [expr {double([$rect yMax]) / $scale}]
        if {$x < 15 || $y < 15 || $r > $width-15 || $t > $height-15} {error "Outside core halo: $name"}
        foreach box $boxes {
            lassign $box x0 y0 r0 t0
            if {$x < $r0+10 && $r+10 > $x0 && $y < $t0+10 && $t+10 > $y0} {
                error "Overlapping 5 um halos at $name"
            }
        }
        lappend boxes [list $x $y $r $t]
        puts $out [format "%s\t%.3f\t%.3f\t%.3f\t%.3f" $name $x $y [expr {$r-$x}] [expr {$t-$y}]]
    }
}
close $out
cut_rows -halo_width_x 5 -halo_width_y 5
source /src/check_cells.tcl
set rows 0.0
foreach row [$block getRows] {
    set box [$row getBBox]
    set rows [expr {$rows + double([$box dx])*[$box dy]/($scale*$scale)}]
}
if {$cells <= 0 || $rows < $cells} {error "Insufficient standard-cell row area"}
puts [format "%d SRAMs %.4f mm2, cells %.4f mm2, rows %.4f mm2, row utilization %.2f%%" \
      [llength $boxes] [expr {$macros/1e6}] [expr {$cells/1e6}] [expr {$rows/1e6}] [expr {100*$cells/$rows}]]
write_def /work/floorplan.def
write_db /work/floorplan.odb
