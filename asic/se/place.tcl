# SPDX-License-Identifier: Apache-2.0
set previous power
source /src/load.tcl
place_pins -hor_layers met3 -ver_layers met2
repair_tie_fanout sky130_fd_sc_hd__conb_1/LO
repair_tie_fanout sky130_fd_sc_hd__conb_1/HI
buffer_ports
global_placement -density 0.62 -initial_place_max_iter 8 -overflow 0.12
write_db /work/global.odb
