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
