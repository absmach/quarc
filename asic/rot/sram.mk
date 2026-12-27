include /src/asic/rot/config.mk
undefine CORE_UTILIZATION
export DESIGN_NAME = quarc_rot_boot
export VERILOG_FILES = $(addprefix /src/,$(shell cat /src/rtl/rot/quarc_rot_boot.f)) /src/asic/rot/sky130_staging.sv
export VERILOG_DEFINES = -D QUARC_ROT_STAGING_MACRO
export VERILOG_TOP_PARAMS = AddrBits 9
export SDC_FILE = /src/asic/rot/boot.sdc
SRAM_NAME = sky130_sram_2kbyte_1rw1r_32x512_8
SRAM_VIEW = /work/views/$(SRAM_NAME)
export ADDITIONAL_LIBS = $(SRAM_VIEW)_TT_1p8V_25C.lib
export ADDITIONAL_LEFS = $(SRAM_VIEW).lef
export ADDITIONAL_GDS = $(SRAM_VIEW).gds
export GLOBAL_CONNECT_TCL = /src/asic/rot/sram_connect.tcl
export DIE_AREA = 0 0 960 860
export CORE_AREA = 10 10 950 850
export PLACE_DENSITY = 0.40
export MACRO_PLACEMENT_TCL = /src/asic/rot/sram_place.tcl
export POST_PDN_TCL = /src/asic/rot/sram_power.tcl
export POST_DETAIL_PLACE_TCL = /src/asic/rot/sram_drive.tcl
export ADDITIONAL_CDLS = $(SRAM_VIEW).lvs.sp
export PRE_FILLCELL_TCL = /src/asic/rot/sram_output.tcl
