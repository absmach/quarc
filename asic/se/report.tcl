# SPDX-License-Identifier: Apache-2.0
report_design_area
check_setup -verbose > /work/$::env(STAGE)-constraints.txt
report_checks -path_delay min_max -fields {slew cap input net} -digits 4 > /work/$::env(STAGE)-paths.txt
report_check_types -max_slew -max_capacitance -violators > /work/$::env(STAGE)-electrical.txt
foreach type {-max -min} {
    report_worst_slack $type -digits 4
    report_tns $type -digits 4
}
