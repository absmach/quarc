include /src/asic/rot/multicorner.mk
export DESIGN_NAME = quarc_rot_managed
export VERILOG_FILES = $(addprefix /src/,$(shell cat /src/rtl/rot/quarc_rot_managed.f))
# The comparator sizing adjustment is specific to the original core layout.
export PRE_DETAIL_ROUTE_TCL = /src/asic/rot/managed_drive.tcl
export SDC_FILE = /src/asic/rot/managed.sdc
