# SPDX-License-Identifier: Apache-2.0
set previous cts
source /src/load.tcl
set_propagated_clock [all_clocks]
estimate_parasitics -placement
check_placement -report_file_name /work/verify-check.json
source /src/check_cells.tcl
source /src/report.tcl
source /src/check_grid.tcl
source /src/boxes.tcl
