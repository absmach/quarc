# SPDX-License-Identifier: Apache-2.0
# The extracted load of SRAM dout0[21] exceeds 27.56 fF with its first
# buffer 137 um away. Move it to a free site in the same row.
set block [ord::get_db_block]
set ram [$block findInst u_image.u_storage.u_sram]
set net [[$ram findITerm {dout0[21]}] getNet]
set buffer [$block findInst wire1773]
if {$buffer eq "NULL" || [[$buffer getMaster] getName] ne "sky130_fd_sc_hd__buf_4" ||
    [[$buffer findITerm A] getNet] ne $net || [$net getITermCount] != 2 ||
    [$buffer getLocation] ne "679880 388960" || [$buffer getOrient] ne "MX"} {
    error "Review SRAM output buffer placement"
}
global_route -start_incremental
foreach pin {A X} {
    set wire [[[$buffer findITerm $pin] getNet] getWire]
    if {$wire ne "NULL"} { odb::dbWire_destroy $wire }
}
$buffer setLocation 542340 388960
check_placement -placeable -verbose
global_route -end_incremental
set report $::env(REPORTS_DIR)/sram_output_drc.rpt
detailed_route -output_drc $report -droute_end_iter 64 -verbose 1
if {![design_is_routed] || ![file exists $report] || [file size $report] != 0} {
    error "SRAM output reroute incomplete or has violations"
}
if {[check_antennas -report_file $::env(REPORTS_DIR)/sram_output_antennas.rpt]} {
    error "SRAM output reroute created antenna violations"
}
