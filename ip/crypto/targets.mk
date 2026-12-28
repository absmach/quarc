# SPDX-License-Identifier: Apache-2.0
.PHONY: formal-kue_policy
formal-kue_policy:
	yosys -q formal/kue_paths.ys
	sby -f formal/kue_policy.sby

.PHONY: formal-crypto-cleanup
formal-crypto-cleanup: formal-kem_scrub formal-kem_memories formal-kem_cleanup formal-kue_scrub

.PHONY: test-crypto-mailbox
test-crypto-mailbox: | build
	verilator --lint-only -Wall --top-module quarc_crypto_service $(CRYPTO_SV)
	verilator --lint-only -Wall rtl/crypto/quarc_crypto_watchdog.sv
	iverilog -g2012 -s tb_crypto_mailbox -o build/crypto-mailbox.vvp \
		rtl/crypto/quarc_crypto_mailbox.sv tb/tb_crypto_mailbox.sv
	vvp build/crypto-mailbox.vvp

.PHONY: crypto-mailbox-ecp5
crypto-mailbox-ecp5: | build
	yosys -ql build/crypto-mailbox-synth.log -p 'read_verilog -sv rtl/crypto/quarc_crypto_mailbox.sv; synth_ecp5 -abc9 -top quarc_crypto_mailbox -json build/crypto-mailbox.json'
	nextpnr-ecp5 --85k --package CABGA381 --speed 6 --out-of-context --threads 1 \
		--router router1 --freq 25 --seed 1 --json build/crypto-mailbox.json \
		--report build/crypto-mailbox-1.json >build/crypto-mailbox-1.log 2>&1
	grep -E 'Max frequency|TRELLIS_COMB:|TRELLIS_FF:|DP16KD:' build/crypto-mailbox-1.log

RANDOM_SV := rtl/crypto/quarc_sha256_block.sv rtl/crypto/quarc_hmac_drbg.sv rtl/crypto/quarc_random.sv
CRYPTO_SV := $(RANDOM_SV) rtl/crypto/quarc_crypto_mailbox.sv rtl/crypto/quarc_crypto_service.sv rtl/crypto/quarc_crypto_watchdog.sv
.PHONY: test-crypto-soc sim-crypto-soc
test-crypto-soc: check-pmp-boot $(SOC_SIM) kat/kem_private.mem | build
	@sh scripts/check_sim.sh crypto-soc $(MAKE) --no-print-directory sim-crypto-soc

sim-crypto-soc: SIM_OPT = -O2
sim-crypto-soc: $(SOC_SIM) $(CRYPTO_SV) fw/boot_crypto.hex fw/boot_crypto.hex.pin kat/kem_private.mem
	$(call run-sim,crypto-soc,tb_crypto_soc,-DQUARC_CRYPTO $(SOC_SIM) $(CRYPTO_SV) tb/tb_crypto_soc.sv)
ifeq ($(SIM),verilator)
	build/vl/crypto-soc/Vtb_crypto_soc +kat
else
	vvp build/sim_crypto-soc.vvp +kat
endif

# Integrated Crypto reference SoC. APB and trusted control are fabric ports.
CRYPTO_SEEDS ?= 1
CRYPTO_ROUTER ?= router1
CRYPTO_SUFFIX := $(if $(filter router1,$(CRYPTO_ROUTER)),,-$(CRYPTO_ROUTER))
CRYPTO_REPORTS = $(foreach seed,$(CRYPTO_SEEDS),build/crypto-soc-route-$(seed)$(CRYPTO_SUFFIX).json)
.PHONY: synth-crypto crypto-soc-ecp5
synth-crypto: build/crypto-soc.json

build/crypto-soc.json: $(ALL_SRCS) $(CRYPTO_SV) fw/boot_crypto.hex fw/boot_crypto.hex.pin | build
	yosys -ql build/crypto-soc-synth.log -p "read_verilog -I rtl $(filter %.v,$(ALL_SRCS)); read_verilog -sv -DQUARC_CRYPTO -I rtl $(filter %.sv,$(ALL_SRCS)) $(CRYPTO_SV); chparam -set IBEX_REGFILE 1 quarc_top; synth_ecp5 -abc9 -top quarc_top -json $@.tmp"
	mv $@.tmp $@

build/crypto-soc-route-%$(CRYPTO_SUFFIX).json: build/crypto-soc.json
	nextpnr-ecp5 --85k --package CABGA381 --speed 6 --out-of-context --threads 1 \
		--router $(CRYPTO_ROUTER) --freq 25 --seed $* --ignore-loops --json $< \
		--report $@.tmp >$(@:.json=.log) 2>&1 \
		|| { tail -20 $(@:.json=.log); exit 1; }
	mv $@.tmp $@

crypto-soc-ecp5: $(CRYPTO_REPORTS)
	python3 scripts/rot_ecp5.py --clock clk_25mhz $(CRYPTO_REPORTS)

# Opt-in NIST samples. Downloads pinned data only when missing.
.PHONY: test-kem-acvp sim-kem-acvp
test-kem-acvp: | build
	@sh scripts/check_sim.sh kem-acvp $(MAKE) --no-print-directory sim-kem-acvp

sim-kem-acvp: SIM_OPT = -O2
sim-kem-acvp: $(NTT_SIM) $(KEM_NTT_SIM) $(KMASK_SIM) $(KEM_SV) | build
	python3 scripts/kem_acvp.py
	$(call run-sim,kem-acvp,tb_kem_acvp,$^ tb/tb_kem_acvp.sv)

.PHONY: prove-crypto
prove-crypto: formal-kem_entropy formal-keccak_schedule formal-crypto-cleanup formal-crypto_watchdog \
              formal-crypto_service formal-crypto_mailbox formal-kue_policy \
              formal-bus_decoder formal-boot_policy formal-request formal-pmp-map formal-pmp-lock

.PHONY: formal-pmp-map
formal-pmp-map: $(IBEX_V)
	sby -f formal/pmp_map.sby

.PHONY: formal-pmp-lock check-pmp-boot
formal-pmp-lock: $(IBEX_V)
	sby -f --sequential formal/pmp_lock.sby

check-pmp-boot: fw/boot_crypto.hex
	python3 scripts/check_pmp_boot.py $< formal/pmp_setup.mem

.PHONY: test-crypto-driver
test-crypto-driver: | build
	mkdir -p build/crypto-driver
	$(CC) -std=c99 -Wall -Wextra -Werror -pedantic -c drivers/crypto/quarc_crypto.c -o build/crypto-driver/quarc_crypto.o
	verilator --cc --exe --build -j 1 --top-module quarc_crypto_mailbox \
		-Mdir build/crypto-driver -CFLAGS "-I$(abspath drivers/crypto) -UNDEBUG" \
		rtl/crypto/quarc_crypto_mailbox.sv $(abspath tb/crypto_driver.cpp) \
		$(abspath build/crypto-driver/quarc_crypto.o)
	build/crypto-driver/Vquarc_crypto_mailbox

.PHONY: test-crypto-driver-soc
test-crypto-driver-soc: check-pmp-boot $(IBEX_V) fw/boot_crypto.hex.pin kat/kem_private.mem | build
	mkdir -p build/crypto-driver-soc
	$(CC) -std=c99 -Wall -Wextra -Werror -pedantic -c drivers/crypto/quarc_crypto.c -o build/crypto-driver-soc/quarc_crypto.o
	verilator --cc --exe --build -j 1 --assert -DQUARC_SIM -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD \
		--top-module tb_crypto_driver_soc -Mdir build/crypto-driver-soc \
		-CFLAGS "-I$(abspath drivers/crypto) -UNDEBUG -O2" \
		$(IBEX_V) -f rtl/crypto/quarc_crypto_v1.f tb/tb_crypto_driver_soc.sv \
		$(abspath tb/crypto_driver_soc.cpp) $(abspath build/crypto-driver-soc/quarc_crypto.o)
	build/crypto-driver-soc/Vtb_crypto_driver_soc

.PHONY: test-crypto-random-soc
test-crypto-random-soc: SIM_OPT = -O2
test-crypto-random-soc: check-pmp-boot $(SOC_SIM) $(CRYPTO_SV) fw/boot_crypto.hex.pin | build
	$(call run-sim,crypto-random-soc,tb_crypto_soc,-DQUARC_CRYPTO -DQUARC_CRYPTO_DRBG $(SOC_SIM) $(CRYPTO_SV) tb/tb_crypto_soc.sv)

.PHONY: test-crypto-reseed test-crypto-random
test-crypto-reseed: | build
	$(call run-sim,crypto-reseed,tb_crypto_reseed,rtl/noise_source.sv rtl/trng.sv rtl/kem_entropy.sv $(RANDOM_SV) tb/tb_crypto_reseed.sv)
	python3 scripts/crypto_random_vectors.py --check-trace build/crypto-reseed.trace

test-crypto-random: test-crypto-reseed | build
	python3 scripts/crypto_random_vectors.py
	verilator --lint-only -Wall --top-module quarc_random $(RANDOM_SV)
	iverilog -g2012 -s tb_crypto_random -o build/crypto-random.vvp $(RANDOM_SV) tb/tb_crypto_random.sv
	vvp build/crypto-random.vvp
	iverilog -g2012 -s tb_hmac_drbg -o build/hmac-drbg.vvp $(RANDOM_SV) tb/tb_hmac_drbg.sv
	vvp build/hmac-drbg.vvp

.PHONY: synth-crypto-random
synth-crypto-random: | build
	yosys -ql build/crypto-random-synth.log -p 'read_verilog -sv $(RANDOM_SV); synth_ecp5 -top quarc_random -json build/crypto-random.json; check -assert'

.PHONY: timing-crypto-random
timing-crypto-random: synth-crypto-random
	nextpnr-ecp5 --85k --package CABGA381 --speed 6 --out-of-context --threads 1 \
		--router router1 --freq 25 --seed 1 --json build/crypto-random.json \
		--report build/crypto-random-route.json >build/crypto-random-route.log 2>&1 || { tail -20 build/crypto-random-route.log; exit 1; }
	grep -E 'Max frequency|TRELLIS_COMB:|TRELLIS_FF:' build/crypto-random-route.log
