# SPDX-License-Identifier: Apache-2.0
set previous hold
source /src/load.tcl
check_placement -report_file_name /work/export-check.json
source /src/check_cells.tcl
write_def /work/service.def
