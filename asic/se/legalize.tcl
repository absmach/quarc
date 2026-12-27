# SPDX-License-Identifier: Apache-2.0
set previous global
source /src/load.tcl
estimate_parasitics -placement
repair_design
if {[info exists ::env(SE_LAYOUT)] && $::env(SE_LAYOUT) in {channels drivers edges}} {source /src/drive.tcl}
write_db /work/repaired.odb
detailed_placement
global_connect
check_placement -report_file_name /work/place-check.json
write_db /work/place.odb
estimate_parasitics -placement
source /src/check_cells.tcl
source /src/report.tcl
source /src/check_grid.tcl
source /src/boxes.tcl
