# SPDX-License-Identifier: Apache-2.0
current_design $::env(CRYPTO_TOP)
create_clock -name core -period 40.0 [get_ports clk*]
set_clock_uncertainty 0.5 [get_clocks core]
set_input_delay -clock core -max 8.0 [all_inputs -no_clock]
set_input_delay -clock core -min 0.5 [all_inputs -no_clock]
set_output_delay -clock core -max 8.0 [all_outputs]
set_output_delay -clock core -min -0.5 [all_outputs]
set_input_transition 0.2 [all_inputs -no_clock]
set_load 0.02 [all_outputs]
