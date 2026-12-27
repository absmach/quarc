# SPDX-License-Identifier: Apache-2.0
foreach rail {VDD VSS} {
    check_power_grid -net $rail -error_file /work/$::env(STAGE)-$rail.err
}
