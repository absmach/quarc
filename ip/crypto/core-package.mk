# SPDX-License-Identifier: Apache-2.0
.DEFAULT_GOAL := test-crypto-core
include ip/crypto/core.mk

kat/kem_private.mem: scripts/gen_mlkem_kat.py
	python3 $<
