# SPDX-License-Identifier: Apache-2.0
# Diagnostic global routing. Preserve the overflow report even on failure.
set previous hold
source /src/load.tcl
set_propagated_clock [all_clocks]
set_global_routing_layer_adjustment met1-met5 0.2
global_route -congestion_iterations 10 -allow_congestion -verbose \
    -congestion_report_file /work/congestion.rpt -guide_file /work/route.guide
write_db /work/route.odb
estimate_parasitics -global_routing
source /src/report.tcl
