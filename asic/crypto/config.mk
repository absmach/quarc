# SPDX-License-Identifier: Apache-2.0
export DESIGN_NAME = $(CRYPTO_TOP)
export PLATFORM = sky130hd
export SYNTH_HDL_FRONTEND = slang
export VERILOG_FILES = $(if $(filter ntt_mulmod,$(CRYPTO_TOP)),/src/rtl/ntt_pkg.sv) /src/rtl/$(CRYPTO_TOP).sv
export SDC_FILE = /src/asic/crypto/constraint.sdc
export CORE_UTILIZATION = 32
export PLACE_DENSITY = 0.45
export HOLD_SLACK_MARGIN = 0.10
