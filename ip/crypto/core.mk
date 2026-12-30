# SPDX-License-Identifier: Apache-2.0
CRYPTO_CORE_LIST := rtl/crypto/quarc_crypto.f
.PHONY: test-crypto-core lint-crypto-core
lint-crypto-core:
	verilator --lint-only -Wno-TIMESCALEMOD --top-module quarc_crypto -f $(CRYPTO_CORE_LIST)

test-crypto-core: lint-crypto-core kat/kem_private.mem
	mkdir -p build/vl/crypto-core
	verilator --binary --timing --assert -j 1 -Wno-TIMESCALEMOD -CFLAGS -O1 \
		--top-module tb_quarc_crypto -Mdir build/vl/crypto-core -f $(CRYPTO_CORE_LIST) tb/tb_quarc_crypto.sv
	build/vl/crypto-core/Vtb_quarc_crypto

# Use only the portable core manifest, including in an extracted archive.
SV2V ?= sv2v
CRYPTO_CORE_RTL := $(filter %.sv,$(file <$(CRYPTO_CORE_LIST)))
.PHONY: synth-crypto-core timing-crypto-core
synth-crypto-core: build/crypto-core.json

build/crypto-core.json: $(CRYPTO_CORE_LIST) $(CRYPTO_CORE_RTL) rtl/ntt_zetas.vh ip/crypto/core.mk
	mkdir -p build
	$(SV2V) -DSYNTHESIS -Irtl $(CRYPTO_CORE_RTL) >build/crypto-core.v.tmp
	yosys -ql build/crypto-core-synth.log -p 'read_verilog build/crypto-core.v.tmp; synth_ecp5 -top quarc_crypto -json $@.tmp; check -assert'
	mv build/crypto-core.v.tmp build/crypto-core.v
	mv $@.tmp $@

timing-crypto-core: build/crypto-core-route.json
	python3 scripts/rot_ecp5.py --clock clk_i $<

build/crypto-core-route.json: build/crypto-core.json
	nextpnr-ecp5 --85k --package CABGA381 --speed 6 --out-of-context --threads 1 \
		--router router2 --router2-alt-weights --freq 25 --seed 1 --json $< --report $@.tmp \
		>build/crypto-core-route.log 2>&1 || { tail -20 build/crypto-core-route.log; exit 1; }
	mv $@.tmp $@
