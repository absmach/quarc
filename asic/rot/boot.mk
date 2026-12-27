include /src/asic/rot/multicorner.mk
export DESIGN_NAME = quarc_rot_boot
export VERILOG_FILES = $(addprefix /src/,$(shell cat /src/rtl/rot/quarc_rot_boot.f))
export PRE_DETAIL_ROUTE_TCL = /src/asic/rot/boot_drive.tcl
export SDC_FILE = /src/asic/rot/boot.sdc
export CORE_UTILIZATION = 24
export PLACE_DENSITY = 0.39
