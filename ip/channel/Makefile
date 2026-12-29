# SPDX-License-Identifier: Apache-2.0
.DEFAULT_GOAL := check-channel-peer
include ip/common/soc.mk
include ip/channel/targets.mk

build:
	mkdir -p build

kat/kem_private.mem: scripts/gen_mlkem_kat.py
	python3 $<

.PHONY: test-channel sim-channel
test-channel: | build
	@sh scripts/check_sim.sh channel $(MAKE) --no-print-directory sim-channel

sim-channel: $(SRC_channel) kat/kem_private.mem | build
	$(call run-sim,channel,tb_channel,$(UNIT_FLAGS) $(SRC_channel))

formal-%:
	sby -f formal/$*.sby
