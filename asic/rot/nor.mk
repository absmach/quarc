include /src/asic/rot/multicorner.mk
export DESIGN_NAME = quarc_rot_nor_storage
export VERILOG_FILES = $(addprefix /src/,$(shell cat /src/rtl/rot/quarc_rot_flash.f /src/rtl/rot/quarc_rot_nor.f))
export PRE_DETAIL_ROUTE_TCL =
export SDC_FILE = /src/asic/rot/nor.sdc
