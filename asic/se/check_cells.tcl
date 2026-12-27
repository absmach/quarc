# SPDX-License-Identifier: Apache-2.0
# Probe and isolation cells have different supply or control requirements.
set count 0
set area 0.0
set dbu [$block getDbUnitsPerMicron]
foreach inst [$block getInsts] {
    set master [$inst getMaster]
    set name [$master getName]
    if {[string match sky130_fd_sc_hd__probe* $name] ||
        [string match sky130_fd_sc_hd__lpflow* $name]} {
        error "Excluded master $name at [$inst getName]"
    }
    if {$name ni [list $large $small]} {
        incr count
        set area [expr {$area + double([$master getWidth])*[$master getHeight]/($dbu*$dbu)}]
    }
}
set available 0.0
foreach row [$block getRows] {
    set rect [$row getBBox]
    set available [expr {$available + double([$rect dx])*[$rect dy]/($dbu*$dbu)}]
}
puts [format "Standard cells %d, area %.4f mm2, row utilization %.2f%%" $count [expr {$area/1e6}] [expr {100*$area/$available}]]
