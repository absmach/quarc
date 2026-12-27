include /src/asic/rot/config.mk
export CORNERS = typ slowcold slowhot fastcold fasthot
export TYP_LIB_FILES = /work/corners/sky130_fd_sc_hd__tt_025C_1v80.lib
export SLOWCOLD_LIB_FILES = /work/corners/sky130_fd_sc_hd__ss_n40C_1v60.lib
export SLOWHOT_LIB_FILES = /work/corners/sky130_fd_sc_hd__ss_100C_1v60.lib
export FASTCOLD_LIB_FILES = /work/corners/sky130_fd_sc_hd__ff_n40C_1v95.lib
export FASTHOT_LIB_FILES = /work/corners/sky130_fd_sc_hd__ff_100C_1v95.lib
export CAP_MARGIN = 15
export SLEW_MARGIN = 15
export PRE_DETAIL_ROUTE_TCL = /src/asic/rot/drive.tcl
