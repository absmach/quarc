.DEFAULT_GOAL := all
include ip/common/soc.mk
STEP1_SRCS := $(ALL_SRCS)

FW_HEX     := fw/boot.hex

.PHONY: test-leakage-fw all sim synth synth-step1 pnr bitstream prog formal clean fw \
        test test-host test-soc test-leakage leakage $(LEAK_TESTS) lint check-cape-sync cape-rtl

all: bitstream

fw: $(FW_HEX)

sim: $(SOC_SIM) $(FW_HEX) $(FW_HEX).pin
	$(call run-sim,soc,tb_top,$(SOC_SIM) tb/tb_top.sv)

# tb_keccak reads reference permutation vectors from kat/
KAT_VEC := kat/keccak_f1600_zero.dat kat/keccak_f1600_count.dat \
           kat/sha3/sha3_256.txt kat/sha3/sha3_512.txt \
           kat/sha3/shake128.txt kat/sha3/shake256.txt kat/sha3/sweep.mem kat/drbg.txt \
           kat/ntt_in1.txt kat/ntt_in2.txt kat/ntt_fwd1.txt kat/ntt_fwd2.txt \
           kat/ntt_inv1.txt kat/ntt_mul.txt kat/ntt_rand.txt rtl/ntt_zetas.vh \
           kat/mlkem_pk.txt kat/mlkem_dk.txt kat/mlkem_ct.txt kat/mlkem_ss.txt kat/mlkem_seed.txt \
           kat/mlkem_pk.mem kat/mlkem_dk.mem kat/kem_private.mem \
           $(foreach d,12 10 4 1,kat/codec_c_$(d).mem kat/codec_b_$(d).mem) \
           kat/samp_ntt_in.txt kat/samp_ntt_out.txt kat/samp_cbd_in.txt kat/samp_cbd_out.txt

# grouped target (&:, GNU make >= 4.3): one generator run, safe under -j
$(KAT_VEC) &: scripts/gen_kat.py scripts/gen_ntt_kat.py scripts/gen_mlkem_kat.py scripts/gen_sha3_sweep.py
	python3 scripts/gen_kat.py
	python3 scripts/gen_sha3_sweep.py
	python3 scripts/gen_ntt_kat.py
	python3 scripts/gen_mlkem_kat.py

# ---------------------------------------------------------------------------
# Unit simulations
# ---------------------------------------------------------------------------
KECCAK := rtl/keccak.v rtl/keccak_engine.v

SRC_keccak        := rtl/keccak.v tb/tb_keccak.sv
SRC_keccak-masked := $(KMASK_SIM) rtl/keccak.v tb/tb_keccak_masked.sv
SRC_mlkem-masked  := rtl/cbd_masked.sv rtl/range_masked.sv tb/tb_mlkem_masked.sv
SRC_mask-prng     := $(KMASK_SIM) tb/tb_mask_prng.sv
SRC_sha3-masked   := $(KMASK_SIM) tb/tb_sha3_masked.sv
SRC_kue           := $(KUE_SV) tb/tb_kue.sv
SRC_policy-store  := rtl/policy_store.sv tb/tb_policy_store.sv
SRC_lifecycle     := rtl/lifecycle.sv tb/tb_lifecycle.sv
SRC_rollback      := rtl/rollback.sv tb/tb_rollback.sv
SRC_kem-sponge    := $(KMASK_SIM) rtl/kem_sponge.sv tb/tb_kem_sponge.sv
SRC_kem-private   := $(NTT_SIM) $(KEM_NTT_SIM) $(KMASK_SIM) $(KEM_SV) tb/tb_kem_private.sv
SRC_bus           := $(filter-out rtl/top.sv rtl/clock_gen.sv,$(SYS_SV)) $(NTT_SIM) $(KEM_NTT_SIM) $(KMASK_SIM) tb/tb_bus.sv
SRC_keccak-c2     := $(KECCAK) tb/tb_keccak_c2.sv
SRC_sha3          := $(KECCAK) rtl/sha3.v tb/tb_sha3.sv
SRC_sha3-sweep    := $(KECCAK) rtl/sha3.v tb/tb_sha3_sweep.sv
SRC_drbg          := $(KECCAK) rtl/drbg.v tb/tb_drbg.sv
SRC_trng          := rtl/trng.sv tb/tb_trng.sv
SRC_ntt           := $(NTT_SIM) tb/tb_ntt.sv
SRC_ntt-c         := $(NTT_SIM) tb/tb_ntt_c.sv
SRC_ntt-rand      := $(if $(filter icarus,$(SIM)),build/v/tb_ntt_rand.v,$(NTT_SV) tb/tb_ntt_rand.sv)
SRC_sampling      := rtl/sampling.v tb/tb_sampling.sv
SRC_shake-sampler := $(KECCAK) rtl/sha3.v rtl/sampling.v rtl/shake_sampler.v tb/tb_shake_sampler.sv
SRC_mlkem-codec   := rtl/mlkem_codec.v tb/tb_mlkem_codec.sv
SRC_mlkem-util    := rtl/mlkem_codec.v rtl/mlkem_compress.v tb/tb_mlkem_util.sv
SRC_mlkem         := $(KECCAK) rtl/sha3.v rtl/shake_sampler.v rtl/sampling.v $(NTT_SIM) rtl/mlkem.v tb/tb_mlkem.v
SRC_drbg-collect  := $(KECCAK) rtl/drbg.v tb/tb_drbg_collect.sv

UNIT_TESTS := policy-store lifecycle rollback kem-sponge kem-private kue mlkem-masked keccak keccak-c2 keccak-masked mask-prng sha3-masked bus sha3 sha3-sweep drbg trng ntt ntt-c ntt-rand sampling \
              shake-sampler mlkem-codec mlkem-util mlkem

.SECONDEXPANSION:
$(addprefix sim-,$(UNIT_TESTS) drbg-collect): sim-%: $$(SRC_$$*) $(KAT_VEC) | build
	$(call run-sim,$*,tb_$(subst -,_,$*),$(SRC_$*))

# This bench uses ntt_pkg types, so for Icarus it is converted together with the RTL.
build/v/tb_ntt_rand.v: tb/tb_ntt_rand.sv $(NTT_SV)
	@mkdir -p $(@D)
	$(SV2V) -Irtl $(NTT_SV) $< > $@.tmp
	mv $@.tmp $@

kat-ntt: sim-ntt
kat-drbg: sim-drbg

# collect a long DRBG bit stream for the SP 800-22 statistical suite
drbg-collect: sim-drbg-collect
	@echo "collected -> build/drbg_bits.txt"

# NIST SP 800-22 statistical suite (17 tests) on DRBG output
PY := $(shell python3 -c "import scipy" 2>/dev/null && echo python3 || (test -x "$(HOME)/.pyenv/shims/python3" && echo "$(HOME)/.pyenv/shims/python3" || echo python3))
sp80022: drbg-collect
	$(PY) scripts/run_sp80022.py

# ---------------------------------------------------------------------------
# SoC simulations: Ibex boots firmware/tests over the real bus. Needs the ibex
# submodule, sv2v and a RISC-V GCC. tb_entropy_soc has no
# target: the current bus does not include the DRBG.
# ---------------------------------------------------------------------------
SOC_TESTS := sha3 ntt ram pmp mlkem mlkem-sw
SOC_CHECKS := test-policy-soc test-boot-soc test-boot-fail-soc $(addprefix test-,$(addsuffix -soc,$(SOC_TESTS)))
test-soc: $(SOC_CHECKS) test-leakage-fw
	@echo "ALL SOC TESTS PASSED"
# The positive and rejection benches both boot the default image.
test-boot-soc test-boot-fail-soc: $(FW_HEX) $(FW_HEX).pin
# Each check runs a sub-make, so shared generated files are built here first.
$(SOC_CHECKS): test-%-soc: $(SOC_SIM) | build
	@scripts/check_sim.sh $*-soc $(MAKE) --no-print-directory $(if $(filter boot,$*),sim,sim-$*-soc)

# First-order leakage of the masked firmware steps, seen from the CPU's registers
# and buses. STEP:RUNS, see fw/boot_leak.c; the last one is a control.
LEAK_FW_RUNS := 0:1000 1:600 2:1000 3:1000 4:500 5:1000 6:150 1:300:unshared
LEAK_FW      := build/vl/leakage-fw/leak
$(LEAK_FW): $(SOC_SIM) tb/leak_soc.cpp tb/leak.vlt | build
	@mkdir -p $(@D)
	verilator --cc --exe --build -j 4 -O3 -CFLAGS -O2 -DQUARC_SIM -Irtl --no-timing \
		-Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD -GBOOT_ROM_FILE='"fw/boot_leak.hex"' \
		--top-module quarc_top -Mdir $(@D) -o leak tb/leak.vlt $(SOC_SIM) $(abspath tb/leak_soc.cpp) > $(@D)/build.log 2>&1 \
		|| { tail -20 $(@D)/build.log; exit 1; }
	touch $@

LEAK_FW_TESTS := $(addprefix test-leakage-fw-,$(subst :,-,$(LEAK_FW_RUNS)))
test-leakage-fw: $(LEAK_FW_TESTS)
$(LEAK_FW_TESTS): test-leakage-fw-%: $(LEAK_FW) fw/boot_leak.hex fw/boot_leak.hex.pin
	@scripts/check_sim.sh leakage-fw-$* $(LEAK_FW) $(subst -, ,$*)

# Test an upgrade without changing the configured board version.
build/boot-v2.hex.pin: $(FW_HEX) $(FW_HEX).pin scripts/pack_boot.py | build
	$(MAKE) -C fw build/boot_phase0.bin
	python3 scripts/pack_boot.py --version 2 fw/build/boot_phase0.bin build/boot-v2.hex

test-policy-soc: build/boot-v2.hex.pin
sim-policy-soc: $(SOC_SIM) build/boot-v2.hex.pin
	$(call run-sim,policy-soc,tb_policy_soc,$(SOC_SIM) tb/tb_policy_soc.sv)

sim-boot-fail-soc: $(SOC_SIM) $(FW_HEX) $(FW_HEX).pin
	$(call run-sim,boot-fail-soc,tb_boot_fail_soc,$(SOC_SIM) tb/tb_boot_fail_soc.sv)

sim-mlkem-soc sim-mlkem-sw-soc: SIM_OPT = -O2
$(addprefix sim-,$(addsuffix -soc,$(SOC_TESTS))): sim-%-soc: $(SOC_SIM) fw/boot_$$(subst -,_,$$*).hex fw/boot_$$(subst -,_,$$*).hex.pin
	$(call run-sim,$*-soc,tb_$(subst -,_,$*)_soc,$(SOC_SIM) tb/tb_$(subst -,_,$*)_soc.sv)

synth: $(ALL_SRCS) $(FW_HEX) $(FW_HEX).pin | build
	rm -f build/quarc.json
	yosys -l build/synth.log -p "read_verilog -I rtl $(filter %.v,$(ALL_SRCS)); read_verilog -sv -I rtl $(filter %.sv,$(ALL_SRCS)); chparam -set IBEX_REGFILE 1 quarc_top; synth_ecp5 -abc9 -top quarc_top -json build/quarc.json"
	@grep -E "Number of cells|LUT4|TRELLIS_FF|EBR" build/synth.log

synth-step1: $(STEP1_SRCS) $(FW_HEX) $(FW_HEX).pin | build
	rm -f build/quarc_step1.json
	yosys -l build/synth_step1.log -p "read_verilog -I rtl $(filter %.v,$(STEP1_SRCS)); read_verilog -sv -I rtl $(filter %.sv,$(STEP1_SRCS)); chparam -set IBEX_REGFILE 1 quarc_top; synth_ecp5 -abc9 -top quarc_top -json build/quarc_step1.json"
	@grep -E "Number of cells|LUT4|TRELLIS_FF|EBR" build/synth_step1.log

# Fails, and leaves no usable bitstream, if the design misses the 25 MHz clock.
pnr: synth boards/ulx3s.lpf
	rm -f build/quarc.config build/quarc.bit build/quarc.svf build/pnr.json
	nextpnr-ecp5 --85k --package CABGA381 --json build/quarc.json \
	             --lpf boards/ulx3s.lpf --textcfg build/quarc.config \
	             --freq 25 --ignore-loops --router router1 --report build/pnr.json > build/pnr.log 2>&1 \
	|| { rm -f build/quarc.config; grep ERROR build/pnr.log; exit 1; }
	@grep -E "Max frequency|critical path" build/pnr.log

bitstream: pnr
	ecppack --svf build/quarc.svf build/quarc.config build/quarc.bit

prog: bitstream
	openFPGALoader -b ulx3s build/quarc.bit

# The integrated boot ordering proof is tracked in the roadmap.
formal: formal-rot_managed formal-rot_slots formal-rot_image formal-rot_recovery formal-policy_init formal-policy_nvm formal-pmp-map formal-pmp-lock formal-keccak_schedule formal-crypto-cleanup formal-crypto_watchdog formal-crypto_service formal-crypto_mailbox formal-rot_storage formal-rot_retire formal-rot_provision formal-rot_anchors formal-rot formal-boot_policy formal-policy_store formal-kue_policy formal-lifecycle_fsm formal-rollback formal-bus_decoder formal-boot_guard
	sby -f formal/request.sby
	sby -f formal/keccak.sby
	sby -f formal/trng_health.sby

kat: $(KAT_VEC)
	python3 scripts/run_kat.py

# ---------------------------------------------------------------------------
# Regression: needs verilator and a C++ compiler, or SIM=icarus with iverilog
# and sv2v (no Ibex submodule or RISC-V toolchain). Testbenches always exit 0, so
# scripts/check_sim.sh decides pass/fail from their output.
# ---------------------------------------------------------------------------
CAPE_GW    := boards/beaglev-fire/gateware
CAPE_HDL   := $(CAPE_GW)/sources/FPGA-design/script_support/components/CAPE/QUARC/HDL

.PHONY: test-pack-boot
test-pack-boot:
	python3 tb/test_pack_boot.py

test: test-host test-pack-boot $(addprefix test-,$(UNIT_TESTS)) test-cape kat $(if $(filter verilator,$(SIM)),test-leakage)
	@echo "ALL TESTS PASSED"

$(addprefix test-,$(UNIT_TESTS)): test-%: $(KAT_VEC) $(NTT_SIM) $(KEM_NTT_SIM) $(KMASK_SIM)
	@scripts/check_sim.sh $* $(MAKE) --no-print-directory sim-$*

# Fixed-versus-random statistics on shared secrets (Verilator only)
LEAK_keccak := --top-module keccak_masked $(KMASK_SV) $(abspath tb/leak_keccak_masked.cpp)
LEAK_ntt    := --top-module ntt -Irtl $(NTT_SV) $(abspath tb/leak_ntt.cpp)
LEAK_mlkem  := --top-module mlkem_masked_top rtl/cbd_masked.sv rtl/range_masked.sv tb/mlkem_masked_top.sv $(abspath tb/leak_mlkem.cpp)
LEAK_TESTS  := leakage-keccak leakage-ntt leakage-mlkem

leakage: $(LEAK_TESTS)
$(LEAK_TESTS): leakage-%: | build
	@mkdir -p build/vl/leakage-$*
	verilator --cc --exe --build -j 4 -O3 -CFLAGS -O2 --public-flat-rw -Wno-fatal -Wno-lint -Wno-style \
		-Mdir build/vl/leakage-$* -o leak $(LEAK_$*)
	build/vl/leakage-$*/leak

test-leakage: $(addprefix test-,$(LEAK_TESTS))
$(addprefix test-,$(LEAK_TESTS)): test-%: | build
	@scripts/check_sim.sh $* $(MAKE) --no-print-directory $*

test-cape: $(KAT_VEC) | build
	@scripts/check_sim.sh cape $(MAKE) --no-print-directory sim-cape

CAPE_V := $(addprefix $(CAPE_HDL)/,apb_quarc.v sha3.v keccak.v keccak_engine.v ntt.v)
sim-cape: | build
	$(call run-sim,cape,tb_apb_quarc,$(CAPE_V) $(CAPE_GW)/tb_apb_quarc.sv)

test-host:
	$(MAKE) -C tools/host_test run

# The cape directory is copied into the Libero tree, so it holds its own Verilog:
# plain copies of the .v files and the sv2v output for SystemVerilog modules.
CAPE_COPIES := rtl/keccak.v rtl/keccak_engine.v rtl/sha3.v $(NTT_V)
cape-rtl: $(CAPE_COPIES)
	cp -f $(CAPE_COPIES) $(CAPE_HDL)/

check-cape-sync: $(CAPE_COPIES)
	@for f in $(CAPE_COPIES); do \
		cmp $$f $(CAPE_HDL)/$$(basename $$f) || { echo "run: make cape-rtl"; exit 1; }; done
	@echo "cape RTL in sync"

# Existing width/unused/style warnings are waived for now; everything else
# (latches, multiple drivers, missing pins, ...) is an error.
LINT_WAIVE := -Wno-DECLFILENAME -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
              -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-CASEINCOMPLETE -Wno-SYNCASYNCNET -Wno-TIMESCALEMOD
LINT_TOPS  := cbd_masked range_masked sha3_masked ntt quarc_bus mlkem drbg trng mlkem_codec mlkem_compress mldsa kue keystore \
              policy_store lifecycle rollback boot_guard spi_slave
lint:
	@for t in $(LINT_TOPS); do echo "lint $$t"; \
		verilator --lint-only -Wall $(LINT_WAIVE) -DQUARC_SIM -Irtl scripts/lint.vlt \
			$(NTT_SV) $(KMASK_SV) rtl/kem_ntt.sv $(filter-out rtl/top.sv,$(SYS_SV)) $(wildcard rtl/*.v) --top-module $$t || exit 1; done

clean:
	rm -rf build/
	$(MAKE) -C fw clean

include ip/rot/Makefile

.PHONY: package-rot test-rot-package
package-rot:
	python3 scripts/package_rot.py

test-rot-package:
	python3 scripts/package_rot.py --test

# Optional RV32IMC evaluation.
ROT_PYTHON ?= $(if $(wildcard build/rot-env/bin/python),build/rot-env/bin/python,python3)
ROT_TARGET := riscv32imc-unknown-none-elf
ROT_CARGO := $(abspath build/rot-cargo)
ROT_ELF := $(ROT_CARGO)/$(ROT_TARGET)/release/quarc-rot-rom
ROM_RTL := -f $(ROT_LIST) rtl/rot/quarc_rom_response.sv
.PHONY: rot-rom test-rot-rom test-rot-rom-ibex

rot-rom: | build
	cargo build --locked --release -j1 --manifest-path fw/rot-rom/Cargo.toml \
		--target-dir "$(ROT_CARGO)" --target $(ROT_TARGET)
	$(ROT_PYTHON) tb/test_rot_rom.py "$(ROT_ELF)"

test-rot-rom: rot-rom
	verilator --lint-only -Wall rtl/rot/quarc_rom_response.sv
	iverilog -g2012 -s tb_rot_rom -o build/rom.vvp $(ROM_RTL) tb/tb_rot_rom.sv
	vvp build/rom.vvp

test-rot-rom-ibex: rot-rom $(IBEX_V)
	@mkdir -p build/vl/rot-rom
	verilator --binary --timing -j 1 -Wno-fatal -Wno-lint -Wno-style \
		-Wno-PINMISSING -Wno-TIMESCALEMOD -DQUARC_SIM -DLIVE_IBEX \
		--top-module tb_rot_rom -Mdir build/vl/rot-rom $(ROM_RTL) \
		$(IBEX_V) -f rtl/rot/quarc_rot_image.f tb/rot_rom_cpu.sv tb/tb_rot_rom.sv
	build/vl/rot-rom/Vtb_rot_rom

include ip/crypto/targets.mk

.PHONY: package-crypto test-crypto-package
package-crypto:
	python3 scripts/package_crypto.py

test-crypto-package:
	python3 scripts/package_crypto.py --test

# Board-only lab fixture, excluded from the reusable IP packages.
ULX_CRYPTO := boards/ulx3s_crypto.sv
.PHONY: test-ulx3s-crypto
test-ulx3s-crypto: SIM_OPT = -O2
test-ulx3s-crypto: $(SOC_SIM) $(CRYPTO_SV) $(ULX_CRYPTO) fw/boot_crypto.hex fw/boot_crypto.hex.pin | build
	$(call run-sim,ulx3s-crypto,tb_ulx3s_crypto,-DQUARC_CRYPTO $(SOC_SIM) $(CRYPTO_SV) $(ULX_CRYPTO) tb/tb_ulx3s_crypto.sv)
ifeq ($(SIM),verilator)
	build/vl/ulx3s-crypto/Vtb_ulx3s_crypto +bad_status
	build/vl/ulx3s-crypto/Vtb_ulx3s_crypto +timeout
else
	vvp build/sim_ulx3s-crypto.vvp +bad_status
	vvp build/sim_ulx3s-crypto.vvp +timeout
endif

build/ulx3s-crypto.json: $(ALL_SRCS) $(CRYPTO_SV) $(ULX_CRYPTO) fw/boot_crypto.hex fw/boot_crypto.hex.pin | build
	yosys -ql build/ulx3s-crypto-synth.log -p "read_verilog -I rtl $(filter %.v,$(ALL_SRCS)); read_verilog -sv -DQUARC_CRYPTO -I rtl $(filter %.sv,$(ALL_SRCS)) $(CRYPTO_SV) $(ULX_CRYPTO); synth_ecp5 -abc9 -top ulx3s_crypto -json $@.tmp"
	mv $@.tmp $@

ULX_CRYPTO_SEEDS ?= 1
ULX_CRYPTO_REPORTS = $(foreach seed,$(ULX_CRYPTO_SEEDS),build/ulx3s-crypto-seed$(seed).json)
ULX_CLOCK = '$$glbnet$$clk_25mhz$$TRELLIS_IO_IN'

# Publish a pair only when routing and the independent clock check pass.
build/ulx3s-crypto-seed%.json build/ulx3s-crypto-seed%.config &: build/ulx3s-crypto.json boards/ulx3s.lpf
	nextpnr-ecp5 --85k --package CABGA381 --speed 6 --threads 1 --router router1 \
		--seed $* --freq 25 --ignore-loops --json $< --lpf boards/ulx3s.lpf \
		--textcfg $(basename $@).config.tmp --report $(basename $@).json.tmp \
		>$(basename $@).log 2>&1 || { tail -20 $(basename $@).log; exit 1; }
	python3 scripts/rot_ecp5.py --clock $(ULX_CLOCK) $(basename $@).json.tmp
	mv $(basename $@).config.tmp $(basename $@).config
	mv $(basename $@).json.tmp $(basename $@).json

.PHONY: timing-ulx3s-crypto bitstream-ulx3s-crypto
timing-ulx3s-crypto: $(ULX_CRYPTO_REPORTS)
	python3 scripts/rot_ecp5.py --clock $(ULX_CLOCK) $^

# The lab image always uses seed 1. A timing sweep never replaces it.
bitstream-ulx3s-crypto: build/ulx3s-crypto-seed1.config build/ulx3s-crypto-seed1.json
	python3 scripts/rot_ecp5.py --clock $(ULX_CLOCK) $(word 2,$^)
	ecppack $< build/ulx3s-crypto.bit.tmp
	mv build/ulx3s-crypto.bit.tmp build/ulx3s-crypto.bit

.PHONY: test-rot-update
test-rot-update: rot-rom
	iverilog -g2012 -s tb_rot_update -o build/rot-update.vvp $(ROM_RTL) \
		-f rtl/rot/quarc_policy_nvm.f -f rtl/rot/quarc_rot_recovery.f tb/tb_rot_update.sv
	vvp build/rot-update.vvp

.PHONY: synth-asic-rot asic-rot check-asic-rot
synth-asic-rot:
	scripts/asic_rot.sh synth

asic-rot:
	scripts/asic_rot.sh

check-asic-rot:
	scripts/asic_rot.sh check

.PHONY: sta-asic-rot check-asic-rot-mc sta-asic-rot-mc
sta-asic-rot:
	scripts/asic_rot.sh sta

check-asic-rot-mc:
	scripts/asic_rot.sh mc

sta-asic-rot-mc:
	scripts/asic_rot.sh sta-mc

.PHONY: synth-asic-rot-managed check-asic-rot-managed sta-asic-rot-managed
synth-asic-rot-managed:
	scripts/asic_rot.sh synth-managed

check-asic-rot-managed:
	scripts/asic_rot.sh managed

sta-asic-rot-managed:
	scripts/asic_rot.sh sta-managed

.PHONY: test-rot-sram synth-asic-rot-sram audit-asic-rot-sram place-asic-rot-sram cts-asic-rot-sram grt-asic-rot-sram check-asic-rot-sram
test-rot-sram:
	scripts/asic_rot.sh test-sram

synth-asic-rot-sram:
	scripts/asic_rot.sh synth-sram

audit-asic-rot-sram:
	scripts/asic_rot.sh audit-sram

.PHONY: macro-drc-asic-rot-sram macro-lvs-asic-rot-sram
macro-drc-asic-rot-sram macro-lvs-asic-rot-sram:
	scripts/asic_rot.sh $(subst -asic-rot,,$@)

.PHONY: render-asic-rot-sram metal-asic-rot-sram drc-asic-rot-sram lvs-asic-rot-sram
render-asic-rot-sram metal-asic-rot-sram drc-asic-rot-sram lvs-asic-rot-sram:
	scripts/asic_rot.sh $(subst -asic-rot,,$@)

check-asic-rot-sram:
	scripts/asic_rot.sh check-sram

grt-asic-rot-sram:
	scripts/asic_rot.sh grt-sram

cts-asic-rot-sram:
	scripts/asic_rot.sh cts-sram

place-asic-rot-sram:
	scripts/asic_rot.sh place-sram

.PHONY: synth-asic-rot-boot check-asic-rot-boot sta-asic-rot-boot
synth-asic-rot-boot:
	scripts/asic_rot.sh synth-boot

check-asic-rot-boot:
	scripts/asic_rot.sh boot

sta-asic-rot-boot:
	scripts/asic_rot.sh sta-boot

.PHONY: synth-asic-rot-nor check-asic-rot-nor sta-asic-rot-nor
synth-asic-rot-nor:
	scripts/asic_rot.sh synth-nor

check-asic-rot-nor:
	scripts/asic_rot.sh nor

sta-asic-rot-nor:
	scripts/asic_rot.sh sta-nor

# Integrated boot reference fixture, outside the CPU-independent RoT package.
test-rot-confirm: ROT_BOOT_ARGS = +confirm
test-rot-restore: ROT_BOOT_ARGS = +restore
test-rot-sram-boot: test-rot-sram
test-rot-sram-boot: ROT_BOOT_FLAGS = -DQUARC_COMBINED -DQUARC_ROT_STAGING_MACRO asic/rot/sky130_staging.sv build/asic-rot-sram32/model.v
test-rot-sram-boot test-rot-combined-boot: ROT_BOOT_ARGS = +repair-nor
test-rot-combined-boot: ROT_BOOT_FLAGS = -DQUARC_COMBINED
test-rot-nor-boot: ROT_BOOT_ARGS = +repair-nor
test-rot-repair-boot: ROT_BOOT_ARGS = +repair
.PHONY: test-rot-boot test-rot-confirm test-rot-restore test-rot-repair-boot test-rot-nor-boot test-rot-combined-boot test-rot-sram-boot
test-rot-boot test-rot-confirm test-rot-restore test-rot-repair-boot test-rot-nor-boot test-rot-combined-boot test-rot-sram-boot: rot-boot-rom $(IBEX_V)
	@mkdir -p build/vl/rot-boot
	verilator --binary --timing -j 1 -Wno-fatal -Wno-lint -Wno-style \
		-Wno-PINMISSING -Wno-TIMESCALEMOD -DQUARC_SIM \
		$(ROT_BOOT_FLAGS) --top-module tb_rot_boot -Mdir build/vl/rot-boot \
		-f rtl/rot/quarc_rot_managed.f -f rtl/rot/quarc_rot_slots.f \
		-f rtl/rot/quarc_rot_image.f rtl/rot/quarc_rom_response.sv \
		rtl/rot/quarc_rot_recovery.sv rtl/rot/quarc_rot_health.sv rtl/rot/quarc_rot_fallback.sv rtl/rot/quarc_rot_repair.sv \
		-f rtl/rot/quarc_rot_flash.f -f rtl/rot/quarc_rot_nor.f rtl/rot/quarc_rot_boot.sv tb/rot_nor_device.sv \
		$(IBEX_V) tb/rot_rom_cpu.sv tb/tb_rot_boot.sv
	build/vl/rot-boot/Vtb_rot_boot $(ROT_BOOT_ARGS)

.PHONY: rot-boot-rom
rot-boot-rom: | build
	cargo build --locked --release -j1 --manifest-path fw/rot-rom/Cargo.toml \
		--features handoff --target-dir "$(ROT_CARGO)-handoff" --target $(ROT_TARGET)
	$(ROT_PYTHON) tb/test_rot_rom.py "$(ROT_CARGO)-handoff/$(ROT_TARGET)/release/quarc-rot-rom" --handoff
