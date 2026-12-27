# SPDX-License-Identifier: Apache-2.0
set previous place
source /src/load.tcl
estimate_parasitics -placement
repair_clock_inverters
clock_tree_synthesis -sink_clustering_enable -repair_clock_nets \
    -root_buf sky130_fd_sc_hd__clkbuf_16 \
    -buf_list {sky130_fd_sc_hd__clkbuf_4 sky130_fd_sc_hd__clkbuf_8 sky130_fd_sc_hd__clkbuf_16}
set_propagated_clock [all_clocks]
report_cts
detailed_placement
estimate_parasitics -placement
global_connect
check_placement -report_file_name /work/cts-check.json
write_db /work/cts.odb
