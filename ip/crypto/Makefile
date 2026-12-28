# SPDX-License-Identifier: Apache-2.0
# Extracted Crypto evaluation archive.
.DEFAULT_GOAL := check-crypto
include ip/common/soc.mk
include ip/crypto/targets.mk

build:
	mkdir -p build

formal-%:
	sby -f formal/$*.sby

kat/kem_private.mem: scripts/gen_mlkem_kat.py
	python3 $<

.PHONY: check-crypto check-ibex lint-crypto
check-crypto: test-crypto-random test-crypto-mailbox test-crypto-driver kat/kem_private.mem

check-ibex:
	@test "$$(git -C "$(IBEX_DIR)" rev-parse HEAD)" = "$$(cat IBEX_REVISION)" \
		|| { echo "Set IBEX_DIR to the checkout pinned in IBEX_REVISION"; exit 1; }
	@test -z "$$(git -C "$(IBEX_DIR)" status --porcelain -- rtl vendor)" \
		|| { echo "Ibex RTL or vendor tree has local changes"; exit 1; }

$(IBEX_V): | check-ibex

lint-crypto: $(IBEX_V)
	verilator --lint-only -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD \
		-DQUARC_SIM --top-module quarc_top $(IBEX_V) -f rtl/crypto/quarc_crypto_v1.f
