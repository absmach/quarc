export DESIGN_NAME = quarc_rot_v1
export PLATFORM = sky130hd
export VERILOG_FILES = $(addprefix /src/,$(shell cat /src/rtl/rot/quarc_rot_v1.f))
export SYNTH_HDL_FRONTEND = slang
export SDC_FILE = /src/asic/rot/constraint.sdc
export CORE_UTILIZATION = 32
export PLACE_DENSITY = 0.45
export HOLD_SLACK_MARGIN = 0.10
