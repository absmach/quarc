# SPDX-License-Identifier: Apache-2.0
# Read the actual GDS without substituting abstract bitcells.
crashbackups stop
drc off
gds flatten true
gds ordering true
gds readonly true
gds read $env(GDS)
load $env(TOP)
select top cell
if {$env(CHECK) eq "drc"} {
    drc style drc(full)
    drc euclidean on
    drc on
    expand
    drc check
    drc catchup
    drc count total
    foreach {rule locations} [drc listall why] {
        puts "Rule $rule, [llength $locations] markers, first [lindex $locations 0]"
    }
    puts "DRC counts: [drc list count total]"
} else {
    port makeall
    extract unique all
    extract style ngspice(si)
    # LVS compares device connectivity. Parasitics are extracted separately by OpenRCX.
    extract no capacitance
    extract no coupling
    extract no lumped
    extract no adjust
    extract all
    ext2spice lvs
    ext2spice scale off
    ext2spice subcircuit top on
    ext2spice global off
    ext2spice -o layout.spice $env(TOP)
}
quit -noprompt
