# SPDX-License-Identifier: Apache-2.0
set previous cts
source /src/load.tcl
set_propagated_clock [all_clocks]
estimate_parasitics -placement
repair_timing -hold -hold_margin 0.1 -max_buffer_percent 12
write_db /work/hold-repair.odb
detailed_placement
global_connect
check_placement -report_file_name /work/hold-check.json
write_db /work/hold.odb
estimate_parasitics -placement
source /src/check_cells.tcl
source /src/report.tcl
source /src/check_grid.tcl
source /src/boxes.tcl
