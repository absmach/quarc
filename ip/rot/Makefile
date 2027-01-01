# SPDX-License-Identifier: Apache-2.0
# Also included by the repository Makefile so both use identical checks.
ROT_MAKEFILE := $(lastword $(MAKEFILE_LIST))
.PHONY: check-rot prove-rot
check-rot: test-rot-combined test-rot-nor test-rot-platform test-rot-repair test-rot-powercut test-rot-fallback test-rot-health test-rot-managed test-rot-slots test-rot-image lint-rot-recovery test-policy-init test-policy-otp test-policy-counter test-policy-fram test-policy-media test-policy-nvm test-rot-isolated test-rot-anchors test-rot-provision test-rot-retire test-rot-storage test-rot-maintenance lint-rot-extended
prove-rot: formal-rot_nor formal-rot_nor_storage formal-rot_spi_nor formal-policy_fram formal-rot_flash formal-rot_supervisor formal-rot_repair formal-rot_fallback formal-rot_health formal-rot_managed formal-rot_slots formal-rot_image formal-rot_recovery formal-policy_init formal-policy_otp formal-policy_counter formal-policy_media formal-policy_nvm formal-rot formal-rot_storage formal-rot_maintenance formal-rot_freeze formal-rot_anchors formal-rot_provision formal-rot_retire \
           formal-policy_store formal-lifecycle_fsm formal-rollback

build:
	mkdir -p build

formal-%:
	sby -f formal/$*.sby

# Standalone Quarc RoT profile. No Ibex checkout or firmware build required.
.PHONY: test-rot lint-rot
ROT_LIST := rtl/rot/quarc_rot_v1.f
build/rot.vvp: $(ROT_LIST) $(shell cat $(ROT_LIST)) tb/tb_quarc_rot.sv | build
	iverilog -g2012 -s tb_quarc_rot -o $@ -f $(ROT_LIST) tb/tb_quarc_rot.sv

test-rot: build/rot.vvp
	vvp build/rot.vvp +trace=build/rot-handoff.csv
	diff -u tb/vectors/rot-handoff.csv build/rot-handoff.csv

lint-rot:
	verilator --lint-only -Wall -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL --top-module quarc_rot_v1 -f rtl/rot/quarc_rot_v1.f

# Run the public policy tests from an empty tree with only declared inputs.
.PHONY: test-rot-isolated
test-rot-isolated:
	@set -eu; tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
		mkdir -p "$$tmp/rtl/rot" "$$tmp/tb/vectors"; \
		cp $(ROT_MAKEFILE) "$$tmp/Makefile"; \
		cp rtl/policy_store.sv rtl/lifecycle.sv rtl/rollback.sv "$$tmp/rtl/"; \
		cp $(ROT_LIST) rtl/rot/quarc_rot_v1.sv "$$tmp/rtl/rot/"; \
		cp tb/tb_quarc_rot.sv "$$tmp/tb/"; \
		cp tb/vectors/rot-handoff.csv "$$tmp/tb/vectors/"; \
		$(MAKE) -C "$$tmp" test-rot lint-rot

.PHONY: test-rot-anchors
test-rot-anchors: | build
	verilator --lint-only -Wall rtl/rot/quarc_rot_anchors.sv
	iverilog -g2012 -s tb_rot_anchors -o build/rot-anchors.vvp -f $(ROT_LIST) \
		rtl/rot/quarc_rot_anchors.sv tb/tb_rot_anchors.sv
	vvp build/rot-anchors.vvp

.PHONY: test-rot-provision
test-rot-provision: | build
	verilator --lint-only -Wall rtl/rot/quarc_rot_provision.sv
	iverilog -g2012 -s tb_rot_provision -o build/rot-provision.vvp \
		rtl/rot/quarc_rot_provision.sv rtl/rot/quarc_rot_anchors.sv tb/tb_rot_provision.sv
	vvp build/rot-provision.vvp

.PHONY: test-rot-retire
test-rot-retire: | build
	verilator --lint-only -Wall rtl/rot/quarc_rot_retire.sv
	iverilog -g2012 -s tb_rot_retire -o build/rot-retire.vvp \
		rtl/rot/quarc_rot_retire.sv rtl/rot/quarc_rot_anchors.sv tb/tb_rot_retire.sv
	vvp build/rot-retire.vvp

.PHONY: test-rot-maintenance
test-rot-maintenance: | build
	verilator --lint-only -Wall rtl/rot/quarc_rot_maintenance.sv
	verilator --lint-only -Wall rtl/rot/quarc_rot_freeze.sv
	iverilog -g2012 -s tb_rot_maintenance -o build/rot-maintenance.vvp \
		-f rtl/rot/quarc_rot_storage.f -f rtl/rot/quarc_rot_maintenance.f tb/tb_rot_maintenance.sv
	vvp build/rot-maintenance.vvp

.PHONY: test-rot-storage
test-rot-storage: | build
	verilator --lint-only -Wall --top-module quarc_rot_storage -f rtl/rot/quarc_rot_storage.f
	iverilog -g2012 -s tb_rot_storage -o build/rot-storage.vvp -f $(ROT_LIST) \
		-f rtl/rot/quarc_rot_storage.f tb/tb_rot_storage.sv
	vvp build/rot-storage.vvp

# Out-of-context ECP5 comparison. Run serially on one available CPU.
ROT_ECP5 := build/rot-ecp5
ROT_STORAGE_LIST := rtl/rot/quarc_rot_storage.f
ROT_SEED ?= 1
ROT_REPORTS = $(foreach p,core extended,$(ROT_ECP5)/$(p)-$(ROT_SEED).json)
.PHONY: rot-ecp5 lint-rot-extended
lint-rot-extended:
	verilator --lint-only -Wall -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL \
		--top-module rot_extended -f $(ROT_LIST) -f $(ROT_STORAGE_LIST) tb/synth/rot_extended.sv

$(ROT_ECP5)/core.json: $(ROT_LIST) $(shell cat $(ROT_LIST))
$(ROT_ECP5)/extended.json: $(ROT_STORAGE_LIST) $(ROT_LIST) $(strip $(file <$(ROT_STORAGE_LIST)) $(file <$(ROT_LIST))) tb/synth/rot_extended.sv
$(ROT_ECP5)/core.json: private ROT_TOP := quarc_rot_v1
$(ROT_ECP5)/extended.json: private ROT_TOP := rot_extended
ROT_COUNTER_LIST := rtl/rot/quarc_policy_counter.f
ROT_COUNTER_REPORT := $(ROT_ECP5)/counter-$(ROT_SEED).json
$(ROT_ECP5)/counter.json: $(ROT_COUNTER_LIST) $(strip $(file <$(ROT_COUNTER_LIST)))
$(ROT_ECP5)/counter.json: private ROT_TOP := quarc_policy_counter
$(ROT_ECP5)/core.json $(ROT_ECP5)/extended.json $(ROT_ECP5)/counter.json:
	@mkdir -p $(@D)
	yosys -ql $(@:.json=.log) -p "read_verilog -sv $(filter %.sv,$^); synth_ecp5 -abc9 -top $(ROT_TOP) -json $@.tmp"
	mv $@.tmp $@

$(ROT_REPORTS) $(ROT_COUNTER_REPORT): $(ROT_ECP5)/%-$(ROT_SEED).json: $(ROT_ECP5)/%.json
	nextpnr-ecp5 --85k --package CABGA381 --speed 6 --out-of-context --threads 1 \
		--router router1 --freq 25 --seed $(ROT_SEED) --json $< --report $@.tmp \
		>$(@:.json=.log) 2>&1 || { tail -30 $(@:.json=.log); exit 1; }
	mv $@.tmp $@

rot-ecp5: lint-rot-extended $(ROT_REPORTS)
	python3 scripts/rot_ecp5.py $(ROT_REPORTS)

.PHONY: policy-counter-ecp5 test-policy-counter
policy-counter-ecp5: $(ROT_COUNTER_REPORT)
	python3 scripts/rot_ecp5.py --clock clk_i $<

test-policy-counter: | build
	verilator --lint-only -Wall -f $(ROT_COUNTER_LIST)
	verilator --lint-only --timing -DPOLICY_COUNTER --top-module tb_policy_fram \
		-f rtl/rot/quarc_rot_managed.f -f $(ROT_COUNTER_LIST) tb/tb_policy_fram.sv
	iverilog -g2012 -DPOLICY_COUNTER -s tb_policy_fram -o build/policy-counter.vvp \
		-f rtl/rot/quarc_rot_managed.f -f $(ROT_COUNTER_LIST) tb/tb_policy_fram.sv
	vvp build/policy-counter.vvp

.PHONY: test-policy-otp
test-policy-otp: | build
	verilator --lint-only -Wall -f rtl/rot/quarc_policy_otp.f
	iverilog -g2012 -s tb_policy_otp -o build/policy-otp.vvp -f rtl/rot/quarc_policy_otp.f tb/tb_policy_otp.sv
	vvp build/policy-otp.vvp
	iverilog -g2012 -DPOLICY_COUNTER -DPOLICY_OTP -s tb_policy_fram -o build/policy-otp-fram.vvp \
		-f rtl/rot/quarc_rot_managed.f -f $(ROT_COUNTER_LIST) -f rtl/rot/quarc_policy_otp.f tb/tb_policy_fram.sv
	vvp build/policy-otp-fram.vvp

.PHONY: test-policy-fram
test-policy-fram: | build
	verilator --lint-only -Wall -f rtl/rot/quarc_policy_fram.f
	verilator --lint-only --timing --top-module tb_policy_fram -f rtl/rot/quarc_rot_managed.f \
		-f rtl/rot/quarc_policy_media.f -f rtl/rot/quarc_policy_fram.f tb/tb_policy_fram.sv
	iverilog -g2012 -s tb_policy_fram -o build/policy-fram.vvp -f rtl/rot/quarc_rot_managed.f \
		-f rtl/rot/quarc_policy_media.f -f rtl/rot/quarc_policy_fram.f tb/tb_policy_fram.sv
	vvp build/policy-fram.vvp

.PHONY: test-policy-media
test-policy-media: | build
	verilator --lint-only -Wall -f rtl/rot/quarc_policy_media.f
	iverilog -g2012 -s tb_policy_media -o build/policy-media.vvp -f rtl/rot/quarc_policy_media.f \
		-f rtl/rot/quarc_policy_nvm.f -f rtl/rot/quarc_policy_init.f tb/tb_policy_media.sv
	vvp build/policy-media.vvp

.PHONY: test-policy-nvm
test-policy-nvm: | build
	verilator --lint-only -Wall -f rtl/rot/quarc_policy_nvm.f
	iverilog -g2012 -s tb_policy_nvm -o build/policy-nvm.vvp -f $(ROT_LIST) \
		-f rtl/rot/quarc_policy_nvm.f tb/tb_policy_nvm.sv
	vvp build/policy-nvm.vvp

.PHONY: test-policy-init
test-policy-init: | build
	verilator --lint-only -Wall -f rtl/rot/quarc_policy_init.f
	iverilog -g2012 -s tb_policy_init -o build/policy-init.vvp rtl/policy_store.sv \
		-f rtl/rot/quarc_policy_nvm.f -f rtl/rot/quarc_policy_init.f tb/tb_policy_init.sv
	vvp build/policy-init.vvp

.PHONY: lint-rot-recovery
lint-rot-recovery:
	verilator --lint-only -Wall -f rtl/rot/quarc_rot_recovery.f

.PHONY: test-rot-image
test-rot-image: | build
	verilator --lint-only -Wall -f rtl/rot/quarc_rot_image.f
	iverilog -g2012 -s tb_rot_image -o build/rot-image.vvp -f rtl/rot/quarc_rot_image.f tb/tb_rot_image.sv
	vvp build/rot-image.vvp

.PHONY: test-rot-slots
test-rot-slots: | build
	verilator --lint-only -Wall -f rtl/rot/quarc_rot_slots.f
	iverilog -g2012 -s tb_rot_slots -o build/rot-slots.vvp -f rtl/rot/quarc_rot_slots.f -f rtl/rot/quarc_rot_image.f tb/tb_rot_slots.sv
	vvp build/rot-slots.vvp

.PHONY: test-rot-managed
test-rot-managed: | build
	verilator --lint-only -Wall -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL --top-module quarc_rot_managed -f rtl/rot/quarc_rot_managed.f
	iverilog -g2012 -s tb_rot_managed -o build/rot-managed.vvp -f rtl/rot/quarc_rot_managed.f tb/tb_rot_managed.sv
	vvp build/rot-managed.vvp

.PHONY: test-rot-health
test-rot-health: | build
	verilator --lint-only -Wall -f rtl/rot/quarc_rot_health.f
	iverilog -g2012 -s tb_rot_health -o build/rot-health.vvp -f rtl/rot/quarc_rot_health.f tb/tb_rot_health.sv
	vvp build/rot-health.vvp

.PHONY: test-rot-fallback
test-rot-fallback: | build
	verilator --lint-only -Wall -f rtl/rot/quarc_rot_fallback.f
	iverilog -g2012 -s tb_rot_fallback -o build/rot-fallback.vvp -f rtl/rot/quarc_rot_fallback.f tb/tb_rot_fallback.sv
	vvp build/rot-fallback.vvp

.PHONY: test-rot-powercut
test-rot-powercut: | build
	iverilog -g2012 -s tb_rot_powercut -o build/rot-powercut.vvp \
		-f rtl/rot/quarc_rot_managed.f -f rtl/rot/quarc_rot_fallback.f -f rtl/rot/quarc_rot_repair.f \
		-f rtl/rot/quarc_rot_flash.f -f rtl/rot/quarc_rot_health.f -f rtl/rot/quarc_rot_supervisor.f \
		-f rtl/rot/quarc_rot_slots.f -f rtl/rot/quarc_rot_image.f tb/tb_rot_powercut.sv
	vvp build/rot-powercut.vvp

.PHONY: test-rot-repair
test-rot-repair: | build
	verilator --lint-only -Wall -f rtl/rot/quarc_rot_repair.f
	iverilog -g2012 -s tb_rot_repair -o build/rot-repair.vvp -f rtl/rot/quarc_rot_repair.f tb/tb_rot_repair.sv
	vvp build/rot-repair.vvp

.PHONY: test-rot-platform
test-rot-platform: | build
	verilator --lint-only -Wall -f rtl/rot/quarc_rot_flash.f
	verilator --lint-only -Wall -f rtl/rot/quarc_rot_health.f -f rtl/rot/quarc_rot_supervisor.f
	iverilog -g2012 -s tb_rot_platform -o build/rot-platform.vvp \
		-f rtl/rot/quarc_rot_flash.f -f rtl/rot/quarc_rot_health.f \
		-f rtl/rot/quarc_rot_supervisor.f tb/tb_rot_platform.sv
	vvp build/rot-platform.vvp

.PHONY: test-rot-nor
test-rot-nor: | build
	verilator --lint-only -Wall --top-module quarc_rot_nor -f rtl/rot/quarc_rot_nor.f
	verilator --lint-only -Wall --top-module quarc_rot_nor_storage -f rtl/rot/quarc_rot_flash.f -f rtl/rot/quarc_rot_nor.f
	iverilog -g2012 -s tb_rot_nor -o build/rot-nor.vvp -f rtl/rot/quarc_rot_flash.f \
		-f rtl/rot/quarc_rot_nor.f tb/rot_nor_device.sv tb/tb_rot_nor.sv
	vvp build/rot-nor.vvp

.PHONY: test-rot-combined
test-rot-combined: | build
	verilator --lint-only --top-module quarc_rot_boot -f rtl/rot/quarc_rot_boot.f
	iverilog -g2012 -s tb_rot_combined -o build/rot-combined.vvp -f rtl/rot/quarc_rot_boot.f \
		tb/rot_nor_device.sv tb/tb_rot_combined.sv
	vvp build/rot-combined.vvp
