# SPDX-License-Identifier: Apache-2.0
# Independent post-route replay with one Liberty file and the extracted wires.
set design /work/results/sky130hd/$::env(ROT_TOP)/base/6_final
read_liberty $::env(LIBERTY)
read_db $design.odb
read_sdc $design.sdc
read_spef $design.spef
set annotation /work/corners/$::env(CORNER).annotation
source /src/asic/rot/check_annotation.tcl
check_setup -verbose
report_units
foreach mode {max min} {
    report_worst_slack -$mode -digits 6
    report_tns -$mode -digits 6
    report_checks -path_delay $mode -format full_clock_expanded -digits 6
}
report_check_types -max_slew -max_capacitance -violators -digits 6
