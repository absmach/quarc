include /src/asic/rot/multicorner.mk
export DESIGN_NAME = quarc_policy_counter
export VERILOG_FILES = $(addprefix /src/,$(shell cat /src/rtl/rot/quarc_policy_counter.f))
export PRE_DETAIL_ROUTE_TCL =
export SDC_FILE = /src/asic/rot/counter.sdc
