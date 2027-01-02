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
GCM_SV            := rtl/crypto/quarc_aes256.sv rtl/crypto/quarc_ghash_step.sv
KEY_RECORD_SV     := $(GCM_SV) rtl/crypto/quarc_key_record.sv
SESSION_SV        := rtl/crypto/quarc_sha256_block.sv rtl/crypto/quarc_session.sv
SRC_session       := $(SESSION_SV) tb/tb_session.sv
test-session sim-session: tb/vectors/session.mem
build/session.json: $(SESSION_SV) | build
	yosys -ql build/session-synth.log -p "read_verilog -sv $^; synth_ecp5 -top quarc_session -json $@.tmp; check -assert"
	mv $@.tmp $@
SRC_x25519        := rtl/crypto/quarc_x25519.sv tb/tb_x25519.sv
test-x25519 sim-x25519: tb/vectors/x25519.mem
build/x25519.json: rtl/crypto/quarc_x25519.sv | build
	yosys -ql build/x25519-synth.log -p "read_verilog -sv $<; synth_ecp5 -top quarc_x25519 -json $@.tmp; check -assert"
	mv $@.tmp $@
GCM_PACKETS_SV    := $(GCM_SV) rtl/crypto/quarc_gcm.sv rtl/crypto/quarc_gcm_packets.sv
PACKETS_SV        := $(SESSION_SV) $(GCM_PACKETS_SV) rtl/crypto/quarc_session_packets.sv
SRC_packets       := $(PACKETS_SV) tb/tb_packets.sv
test-packets sim-packets: tb/vectors/packets.mem
build/packets.json: $(PACKETS_SV) | build
	yosys -ql build/packets-synth.log -p "read_verilog -sv $^; synth_ecp5 -top quarc_session_packets -json $@.tmp; check -assert"
	mv $@.tmp $@
SRC_gcm           := $(GCM_PACKETS_SV) tb/tb_gcm.sv
test-gcm sim-gcm: tb/vectors/gcm.mem
build/gcm.json: $(GCM_SV) rtl/crypto/quarc_gcm.sv | build
	yosys -ql build/gcm-synth.log -p "read_verilog -sv $^; synth_ecp5 -top quarc_gcm -json $@.tmp; check -assert"
	mv $@.tmp $@
SRC_gcm-random    := $(GCM_PACKETS_SV) tb/tb_gcm_random.sv
test-gcm-random sim-gcm-random: tb/vectors/gcm_random.mem
SRC_key-record    := $(KEY_RECORD_SV) tb/tb_key_record.sv
SRC_key-fram      := rtl/crypto/quarc_key_fram.sv tb/tb_key_fram.sv
FRAM_KUE_SV := $(KEY_RECORD_SV) rtl/crypto/quarc_persistent_kue.sv rtl/crypto/quarc_key_fram.sv rtl/crypto/quarc_fram_kue.sv
SRC_fram-cleanup := $(KUE_SV) $(FRAM_KUE_SV) tb/tb_fram_cleanup.sv
PERSISTENT_KEM_SV := $(filter-out rtl/kem_private.sv,$(KEM_SV)) $(KEY_RECORD_SV) rtl/crypto/quarc_persistent_kue.sv rtl/crypto/quarc_persistent_kem.sv
SRC_persistent-kem := $(NTT_SIM) $(KEM_NTT_SIM) $(KMASK_SIM) $(PERSISTENT_KEM_SV) tb/tb_persistent_kem.sv
OTP_KEM_SV := $(PERSISTENT_KEM_SV) rtl/crypto/quarc_key_anchor.sv rtl/crypto/quarc_key_fram.sv rtl/crypto/quarc_otp_kem.sv
SRC_otp-kem := $(NTT_SIM) $(KEM_NTT_SIM) $(KMASK_SIM) $(OTP_KEM_SV) tb/tb_otp_kem.sv
MANAGED_KEM_SV := $(OTP_KEM_SV) rtl/crypto/quarc_managed_kem.sv
SRC_managed-kem := $(NTT_SIM) $(KEM_NTT_SIM) $(KMASK_SIM) $(MANAGED_KEM_SV) rtl/lifecycle.sv rtl/policy_store.sv tb/tb_managed_kem.sv
SRC_key-anchor := rtl/crypto/quarc_key_anchor.sv tb/tb_key_anchor.sv
SRC_retained-slot := rtl/keystore.sv rtl/crypto/quarc_retained_slot.sv tb/tb_retained_slot.sv
SRC_retained-kue  := $(NTT_SIM) $(KEM_NTT_SIM) $(KMASK_SIM) $(KEM_SV) rtl/crypto/quarc_retained_slot.sv rtl/crypto/quarc_retained_kue.sv tb/tb_retained_kue.sv
SRC_policy-store  := rtl/policy_store.sv tb/tb_policy_store.sv
SRC_lifecycle     := rtl/lifecycle.sv tb/tb_lifecycle.sv
SRC_rollback      := rtl/rollback.sv tb/tb_rollback.sv
SRC_kem-entropy   := rtl/noise_source.sv rtl/trng.sv rtl/kem_entropy.sv tb/tb_kem_entropy.sv
SRC_kem-sponge    := $(KMASK_SIM) rtl/kem_sponge.sv tb/tb_kem_sponge.sv
SRC_kem-private   := $(NTT_SIM) $(KEM_NTT_SIM) $(KMASK_SIM) $(KEM_SV) tb/tb_kem_private.sv
SRC_bus           := $(filter-out rtl/top.sv rtl/clock_gen.sv,$(SYS_SV)) $(NTT_SIM) $(KEM_NTT_SIM) $(KMASK_SIM) tb/tb_bus.sv
SRC_keccak-c2     := $(KECCAK) tb/tb_keccak_c2.sv
SRC_sha3          := $(KECCAK) rtl/sha3.v tb/tb_sha3.sv
SRC_sha3-sweep    := $(KECCAK) rtl/sha3.v tb/tb_sha3_sweep.sv
SRC_drbg          := $(KECCAK) rtl/drbg.sv tb/tb_drbg.sv
SRC_trng          := rtl/trng.sv tb/tb_trng.sv
SRC_timer         := rtl/timer.sv tb/tb_timer.sv
SRC_uart          := rtl/uart.sv tb/tb_uart.sv
sim-kem-gate: UNIT_FLAGS += -DQUARC_CRYPTO_RETAIN
SRC_kem-gate      := $(NTT_SIM) $(KEM_NTT_SIM) $(KMASK_SIM) $(KEM_SV) rtl/crypto/quarc_retained_slot.sv rtl/crypto/quarc_retained_kue.sv tb/tb_kem_gate.sv
SRC_ntt           := $(NTT_SIM) tb/tb_ntt.sv
SRC_ntt-c         := $(NTT_SIM) tb/tb_ntt_c.sv
SRC_ntt-rand      := $(if $(filter icarus,$(SIM)),build/v/tb_ntt_rand.v,$(NTT_SV) tb/tb_ntt_rand.sv)
SRC_sampling      := rtl/sampling.v tb/tb_sampling.sv
SRC_shake-sampler := $(KECCAK) rtl/sha3.v rtl/sampling.v rtl/shake_sampler.v tb/tb_shake_sampler.sv
SRC_mlkem-codec   := rtl/mlkem_codec.v tb/tb_mlkem_codec.sv
MLDSA_COMMON := rtl/crypto/quarc_mldsa_xof.sv rtl/crypto/quarc_mldsa_poly.sv
MLDSA_SV := $(MLDSA_COMMON) rtl/crypto/quarc_mldsa_verify.sv
SRC_handshake := $(NTT_SIM) $(KEM_NTT_SIM) $(KMASK_SIM) $(KEM_SV) $(PACKETS_SV) rtl/keccak.v $(MLDSA_SV) rtl/crypto/quarc_x25519.sv rtl/crypto/quarc_handshake.sv tb/tb_handshake.sv
sim-handshake: SIM_OPT = -O2
test-handshake sim-handshake: tb/vectors/handshake.mem rtl/crypto/mldsa_zetas.mem
SRC_mldsa-keygen := rtl/crypto/quarc_sha256_block.sv rtl/crypto/quarc_hmac_drbg.sv rtl/crypto/quarc_random.sv rtl/keccak.v $(MLDSA_COMMON) rtl/crypto/quarc_mldsa_keygen.sv tb/tb_mldsa_keygen.sv
test-mldsa-keygen sim-mldsa-keygen: tb/vectors/mldsa-keygen.bin rtl/crypto/mldsa_zetas.mem
MANAGED_SIGN := $(shell cat rtl/crypto/quarc_managed_sign.f)
CHANNEL_SV := $(PACKETS_SV) rtl/crypto/quarc_hmac_drbg.sv rtl/crypto/quarc_random.sv rtl/keccak.v $(MLDSA_SV) rtl/crypto/quarc_x25519.sv rtl/crypto/quarc_handshake.sv rtl/crypto/quarc_channel.sv
include ip/channel/targets.mk
build/channel.json: $(CHANNEL_SV) rtl/crypto/mldsa_zetas.mem | build
	yosys -ql build/channel-synth.log -p "read_verilog -sv $(CHANNEL_SV); synth_ecp5 -top quarc_channel -json $@.tmp; check -assert"
	mv $@.tmp $@
SRC_managed-sign := $(MANAGED_SIGN) tb/tb_managed_sign.sv
SRC_managed-sign-shared := $(SRC_managed-sign) tb/tb_managed_sign_shared.sv
test-managed-sign-shared sim-managed-sign-shared test-managed-sign sim-managed-sign: rtl/crypto/mldsa_zetas.mem
.PHONY: test-managed-sign-openssl test-managed-sign-shared-openssl test-managed-sign-equivalence
test-managed-sign-openssl test-managed-sign-shared-openssl: test-%-openssl: test-%
	python3 scripts/managed_sign.py build/$*.bin

test-managed-sign-equivalence: test-managed-sign-openssl test-managed-sign-shared-openssl
	cmp build/managed-sign.bin build/managed-sign-shared.bin

MLDSA_SIGN := $(shell cat rtl/crypto/quarc_mldsa_sign.f)
SRC_mldsa-sign := $(MLDSA_SIGN) rtl/crypto/quarc_mldsa_verify.sv tb/tb_mldsa_sign.sv
test-mldsa-sign sim-mldsa-sign: tb/vectors/mldsa-sign.bin rtl/crypto/mldsa_zetas.mem
.PHONY: test-mldsa-sign-openssl
test-mldsa-sign-openssl: test-mldsa-sign
	python3 scripts/mldsa_sign.py --check build/mldsa-signatures.bin

MLDSA_BOOT := $(shell cat rtl/crypto/quarc_mldsa_boot.f)
SRC_mldsa-rotation := $(MLDSA_BOOT) $(filter-out $(MLDSA_BOOT),$(file <rtl/rot/quarc_rot_storage.f)) $(strip $(file <rtl/rot/quarc_rot_maintenance.f)) tb/tb_mldsa_rotation.sv
test-mldsa-rotation sim-mldsa-rotation: tb/vectors/mldsa-retire.bin
test-mldsa-rotation sim-mldsa-rotation test-mldsa-recovery sim-mldsa-recovery: tb/mldsa_pair_fixture.svh
SRC_mldsa-boot := $(MLDSA_BOOT) tb/tb_mldsa_boot.sv
SRC_mldsa-recovery := $(MLDSA_BOOT) tb/tb_mldsa_recovery.sv
test-mldsa-rotation sim-mldsa-rotation test-mldsa-boot sim-mldsa-boot test-mldsa-recovery sim-mldsa-recovery: tb/mldsa_boot_fixture.svh tb/vectors/mldsa-boot.bin rtl/crypto/mldsa_zetas.mem
SRC_mldsa-verify := rtl/keccak.v $(MLDSA_SV) tb/tb_mldsa_verify.sv
test-mldsa-verify sim-mldsa-verify: tb/vectors/mldsa65.bin rtl/crypto/mldsa_zetas.mem
SRC_mldsa-edges := rtl/keccak.v $(MLDSA_SV) tb/tb_mldsa_edges.sv
test-mldsa-edges sim-mldsa-edges: rtl/crypto/mldsa_zetas.mem
SRC_mlkem-util    := rtl/mlkem_codec.v rtl/mlkem_compress.v tb/tb_mlkem_util.sv
SRC_mlkem         := $(KECCAK) rtl/sha3.v rtl/shake_sampler.v rtl/sampling.v $(NTT_SIM) rtl/mlkem.v tb/tb_mlkem.v
SRC_drbg-collect  := $(KECCAK) rtl/drbg.sv tb/tb_drbg_collect.sv

UNIT_TESTS := managed-sign-shared managed-sign mldsa-sign mldsa-keygen mldsa-boot mldsa-recovery mldsa-rotation mldsa-verify mldsa-edges managed-kem key-anchor otp-kem key-fram fram-cleanup persistent-kem gcm gcm-random x25519 session packets handshake channel key-record retained-kue retained-slot policy-store lifecycle rollback kem-entropy kem-sponge kem-private kue mlkem-masked keccak keccak-c2 keccak-masked mask-prng sha3-masked bus sha3 sha3-sweep drbg trng timer uart kem-gate ntt ntt-c ntt-rand sampling \
              shake-sampler mlkem-codec mlkem-util mlkem

# Random traffic against independent Python models. cocotb comes with the OSS CAD Suite.
RANDOM_SEEDS ?= 1 2 3
RANDOM_RUN = tabbypy3 tb/random/run.py $(1) --top $(1) $(addprefix --seed ,$(RANDOM_SEEDS)) \
             $(addprefix --extra-seed ,$(RANDOM_EXTRA))
.PHONY: test-random test-random-channel test-random-drbg test-random-rot test-random-policy test-random-mailbox test-random-packets test-random-bus test-random-kue test-random-kue-compact test-random-kue-full
test-random: test-random-channel test-random-drbg test-random-rot test-random-policy test-random-mailbox test-random-packets test-random-bus test-random-kue test-random-kue-compact test-random-kue-full
test-random-kue: $(KUE_SV)
	$(call RANDOM_RUN,kue) -GPairs=8 $^
test-random-kue-compact: $(KUE_SV)
	$(call RANDOM_RUN,kue) -GPairs=8 -GOmitSlotZero=1 $^
test-random-channel: export X25519_VECTORS = $(abspath tb/vectors/x25519.mem)
test-random-channel: $(PACKETS_SV) $(addprefix rtl/crypto/quarc_,hmac_drbg.sv random.sv handshake.sv channel.sv) tb/random/channel_stubs.sv
	$(call RANDOM_RUN,quarc_channel) -GBlockBits=2 -GTimeoutBits=15 -GPacketTimeoutBits=11 $^
test-random-drbg: $(addprefix rtl/crypto/quarc_,sha256_block.sv hmac_drbg.sv random.sv)
	$(call RANDOM_RUN,quarc_random) -GReseedInterval=3 $^
test-random-rot: $(shell cat rtl/rot/quarc_rot_v1.f)
	$(call RANDOM_RUN,quarc_rot_v1) -GMinimumVersion=7 $^
test-random-policy: rtl/policy_store.sv $(addprefix rtl/rot/quarc_policy_,nvm.sv media.sv fram.sv) tb/random/policy_chain.sv
	$(call RANDOM_RUN,policy_chain) $^
test-random-mailbox: rtl/crypto/quarc_crypto_mailbox.sv
	$(call RANDOM_RUN,quarc_crypto_mailbox) $^
test-random-packets: export GCM_VECTORS = $(abspath tb/vectors/gcm_random.mem)
test-random-packets: $(PACKETS_SV)
	$(call RANDOM_RUN,quarc_session_packets) -GBlockBits=2 $^
build/random-rom.hex: | build
	python3 -c "import random; print(*('%08x' % random.getrandbits(32) for _ in range(8192)), sep='\n')" >$@
# The fast UART keeps its bytes short. The testbench loops its pins back.
test-random-bus: export ROM = $(abspath build/random-rom.hex)
test-random-bus: $(filter-out rtl/top.sv rtl/clock_gen.sv rtl/policy_store.sv rtl/boot_guard.sv rtl/rollback.sv,$(SYS_SV)) $(NTT_SV) rtl/kem_ntt.sv $(KMASK_SV) | rtl/ntt_zetas.vh build/random-rom.hex
	$(call RANDOM_RUN,quarc_bus) -DQUARC_SIM -GCLK_FREQ=921600 '-GBOOT_ROM_FILE="$(ROM)"' $^
# Full-size keys: a short run for the addresses.
test-random-kue-full: export OPERATIONS = 60
test-random-kue-full: $(KUE_SV)
	$(call RANDOM_RUN,kue) $^

# Public edge-case vectors. Downloads pinned files only when missing.
WYCHEPROOF := x25519 gcm verify sign kem
WTOP_x25519 := tb_x25519
WTOP_gcm := tb_gcm_random
WTOP_verify := tb_mldsa_verify
WTOP_sign := tb_mldsa_sign_vectors
WTOP_kem := tb_kem_acvp
WSRC_x25519 = $(SRC_x25519)
WSRC_gcm = $(SRC_gcm-random)
WSRC_verify = $(SRC_mldsa-verify)
WSRC_sign = $(MLDSA_SIGN) tb/tb_mldsa_sign_vectors.sv
WSRC_kem = $(NTT_SV) rtl/kem_ntt.sv $(KMASK_SV) $(KEM_SV) tb/tb_kem_acvp.sv
WYCHEPROOF_JOBS ?= 4
.PHONY: test-wycheproof wycheproof-vectors $(addprefix test-wycheproof-,$(WYCHEPROOF))
test-wycheproof: $(addprefix test-wycheproof-,$(WYCHEPROOF))
wycheproof-vectors:
	python3 scripts/wycheproof.py
$(addprefix test-wycheproof-,$(WYCHEPROOF)): test-wycheproof-%: wycheproof-vectors rtl/ntt_zetas.vh rtl/crypto/mldsa_zetas.mem
	@mkdir -p build/vl/wycheproof-$*
	verilator --binary --timing --assert -j 2 -O3 -Wno-fatal -Wno-lint -Wno-style -CFLAGS -O2 -DQUARC_SIM -Irtl \
		--top-module $(WTOP_$*) -Mdir build/vl/wycheproof-$* $(WSRC_$*) >build/wycheproof/$*.build.log
	ls build/wycheproof/$*.[0-9] | xargs -P $(WYCHEPROOF_JOBS) -n 1 scripts/run_vectors.sh build/vl/wycheproof-$*/V$(WTOP_$*)

# Lines and branches of the design that the tests reach. Every test runs as
# usual, with scripts/coverage ahead of the real simulators. See docs/coverage.md.
COVERAGE_ROT := $(addprefix test-rot-,anchors provision retire maintenance storage image slots managed health fallback powercut repair platform nor combined) \
                $(addprefix test-policy-,counter otp fram media nvm init)
COVERAGE_TESTS ?= $(addprefix test-,$(UNIT_TESTS)) test-random test-rot $(COVERAGE_ROT) test-crypto-mailbox test-crypto-random \
                  test-se-admission test-se-alert test-sign-supervisor
.PHONY: coverage coverage-run
coverage-run: export COVERAGE_DIR = $(abspath build/coverage)
coverage-run: export PATH := $(abspath scripts/coverage):$(PATH)
coverage-run:
	mkdir -p $(COVERAGE_DIR)
	$(MAKE) -k $(COVERAGE_TESTS) SIM=verilator RANDOM_SEEDS=1
coverage: coverage-run
	python3 scripts/coverage_report.py build/coverage

.SECONDEXPANSION:
$(addprefix sim-,$(UNIT_TESTS) drbg-collect): sim-%: $$(SRC_$$*) $(KAT_VEC) | build
	$(call run-sim,$*,tb_$(subst -,_,$*),$(UNIT_FLAGS) $(SRC_$*))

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
SOC_CHECKS := test-policy-soc test-boot-soc test-boot-fail-soc test-watchdog-soc $(addprefix test-,$(addsuffix -soc,$(SOC_TESTS)))
test-soc: $(SOC_CHECKS) test-se-admission test-se-crypto test-leakage-fw
	@echo "ALL SOC TESTS PASSED"
# The positive and rejection benches both boot the default image.
test-boot-soc test-boot-fail-soc test-watchdog-soc: $(FW_HEX) $(FW_HEX).pin
# Each check runs a sub-make, so shared generated files are built here first.
$(SOC_CHECKS): test-%-soc: $(SOC_SIM) | build
	@scripts/check_sim.sh $*-soc $(MAKE) --no-print-directory $(if $(filter boot,$*),sim,sim-$*-soc)

# First-order leakage of the masked firmware steps, seen from the CPU's registers
# and buses. STEP:RUNS, see fw/boot_leak.c; the last one is a control.
# The control must exceed |t| 14. Unmasked bits reach about 0.6*sqrt(RUNS).
LEAK_FW_RUNS := 0:1000 1:600 2:1000 3:1000 4:500 5:1000 6:150 1:1000:unshared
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
build/boot-v2.hex build/boot-v2.hex.pin &: $(FW_HEX) $(FW_HEX).pin scripts/pack_boot.py | build
	$(MAKE) -C fw build/boot_phase0.bin
	python3 scripts/pack_boot.py --version 2 fw/build/boot_phase0.bin build/boot-v2.hex

SE_CRYPTO_SV := rtl/se/quarc_se_admission.sv rtl/crypto/quarc_crypto_mailbox.sv \
                rtl/crypto/quarc_crypto_watchdog.sv rtl/crypto/quarc_crypto.sv
.PHONY: test-se-crypto
test-se-crypto: SIM_OPT = -O1
test-se-crypto: $(SOC_SIM) $(SE_CRYPTO_SV) $(FW_HEX) $(FW_HEX).pin kat/kem_private.mem | build
	python3 scripts/check_pmp_boot.py $(FW_HEX) formal/pmp_setup.mem
	$(call run-sim,se-crypto,tb_se_crypto,-DQUARC_SE_ADMISSION -DQUARC_SE_CRYPTO $(SOC_SIM) $(SE_CRYPTO_SV) tb/tb_se_crypto.sv)

SE_SPI_RTL := rtl/se/quarc_se_spi.sv
.PHONY: timing-se-spi timing-se-status
timing-se-spi: $(SE_SPI_RTL)
timing-se-status: $(SE_SPI_RTL) rtl/se/quarc_se_status.sv
timing-se-spi timing-se-status: timing-se-%: | build
	yosys -ql build/se-$*-synth.log -p 'read_verilog -sv $^; synth_ecp5 -top quarc_se_$* -json build/se-$*.json; check -assert; stat'
	nextpnr-ecp5 --85k --package CABGA381 --speed 6 --out-of-context --threads 1 --freq 25 --seed 1 \
		--json build/se-$*.json --report build/se-$*-route.json >build/se-$*-route.log 2>&1
	python3 scripts/rot_ecp5.py --clock clk build/se-$*-route.json

SE_STATUS_SIM := build/vl/se-status/Vtb_channel
SE_STATUS_RTL := rtl/se/quarc_se_admission.sv $(SE_SPI_RTL) rtl/se/quarc_se_status.sv
$(SE_STATUS_SIM): $(SE_STATUS_RTL) tb/se_status.svh tb/se_spi_transfer.svh $(filter rtl/%,$(CHANNEL_INPUTS)) $(CHANNEL_FILELIST) tb/tb_channel.sv rtl/ntt_zetas.vh rtl/crypto/mldsa_zetas.mem
	mkdir -p $(@D)
	verilator --binary --timing --assert -j 1 -Wno-fatal -Wno-lint -Wno-style -CFLAGS -O2 \
		-DQUARC_SIM -DQUARC_SE_STATUS --top-module tb_channel -GNegotiationBits=26 \
		-Mdir $(@D) -f $(CHANNEL_FILELIST) $(SE_STATUS_RTL) tb/tb_channel.sv

.PHONY: test-se-status
test-se-status: $(SE_STATUS_SIM)
	verilator --lint-only -Wall --top-module quarc_se_status $(SE_STATUS_RTL)
	PYTHONPATH=drivers/crypto:drivers/se python3 tb/test_se_status.py $(SE_STATUS_SIM)

SE_HOST_RTL := $(SE_STATUS_RTL) rtl/se/quarc_se_peripheral_scrub.sv \
	rtl/se/quarc_se_ram.sv rtl/se/quarc_se_alert.sv \
	rtl/se/quarc_se_enrollment.sv rtl/se/quarc_se_host.sv
SE_HOST_SOC := $(IBEX_V) $(filter-out $(KEM_SV),$(SYS_SV))
SE_HOST_FLAGS := -DQUARC_SE_HOST -DQUARC_SE_ADMISSION -Irtl -f $(CHANNEL_FILELIST)
.PHONY: lint-se-host
lint-se-host: $(IBEX_V)
	verilator --lint-only -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD --top-module quarc_se_host \
		-DQUARC_SIM $(SE_HOST_FLAGS) $(SE_HOST_SOC) $(SE_HOST_RTL)

SE_HOST_SIM := build/vl/se-host/Vtb_se_host
$(SE_HOST_SIM): $(SE_HOST_RTL) $(SE_HOST_SOC) $(filter rtl/%,$(CHANNEL_INPUTS)) $(CHANNEL_FILELIST) tb/tb_se_host.sv formal/pmp_policy.svh tb/se_spi_transfer.svh rtl/ntt_zetas.vh rtl/crypto/mldsa_zetas.mem | build
	mkdir -p $(@D)
	verilator --binary --timing --assert -j 1 -Wno-fatal -Wno-lint -Wno-style -CFLAGS -O2 \
		-DQUARC_SIM --top-module tb_se_host -Mdir $(@D) $(SE_HOST_FLAGS) $(SE_HOST_SOC) $(SE_HOST_RTL) tb/tb_se_host.sv

.PHONY: test-se-host
test-se-host: $(SE_HOST_SIM) $(FW_HEX) $(FW_HEX).pin
	python3 scripts/check_pmp_boot.py $(FW_HEX) formal/pmp_setup.mem
	$(SE_HOST_SIM) +storage-fault
	$(SE_HOST_SIM) +sha-fault
	$(SE_HOST_SIM) +ntt-fault
	$(SE_HOST_SIM) +rma
	$(SE_HOST_SIM) +mfg
	$(SE_HOST_SIM) +restart
	set -e; for fault in 0 1 2; do $(SE_HOST_SIM) +cpu-fault=$$fault; $(SE_HOST_SIM) +entropy-fault=$$fault; done
	PYTHONPATH=drivers/crypto:drivers/se python3 tb/test_se_status.py $(SE_HOST_SIM) --soc

.PHONY: test-se-peripheral-scrub
test-se-peripheral-scrub: rtl/se/quarc_se_peripheral_scrub.sv tb/tb_se_peripheral_scrub.sv | build
	verilator --lint-only -Wall $<
	iverilog -g2012 -s tb_se_peripheral_scrub -o build/se-peripheral-scrub.vvp $^
	vvp build/se-peripheral-scrub.vvp

.PHONY: test-se-ram
test-se-ram: rtl/data_ram.sv rtl/se/quarc_se_ram.sv tb/tb_se_ram.sv | build
	iverilog -g2012 -s tb_se_ram -o build/se-ram.vvp $^
	vvp build/se-ram.vvp
	iverilog -g2012 -s tb_se_ram -Ptb_se_ram.Compact=1 -o build/se-ram-small.vvp $^
	vvp build/se-ram-small.vvp

.PHONY: test-se-alert
test-se-alert: rtl/se/quarc_se_alert.sv tb/tb_se_alert.sv | build
	verilator --lint-only -Wall $<
	iverilog -g2012 -s tb_se_alert -o build/se-alert.vvp $^
	vvp build/se-alert.vvp

.PHONY: test-se-spi
test-se-spi: rtl/se/quarc_se_spi.sv tb/tb_se_spi.sv | build
	verilator --lint-only -Wall rtl/se/quarc_se_spi.sv
	iverilog -g2012 -s tb_se_spi -o build/se-spi.vvp $^
	vvp build/se-spi.vvp
	PYTHONPATH=drivers/se python3 tb/test_se_spi.py

.PHONY: test-se-admission sim-se-admission
SE_ADMISSION_SIM = $(if $(filter verilator,$(SIM)),build/vl/se-admission/Vtb_se_admission,vvp build/sim_se-admission.vvp)
test-se-admission: $(SOC_SIM) $(FW_HEX) $(FW_HEX).pin | build
	python3 scripts/check_pmp_boot.py $(FW_HEX) formal/pmp_setup.mem
	verilator --lint-only -Wall rtl/se/quarc_se_admission.sv
	@sh scripts/check_sim.sh se-admission $(MAKE) --no-print-directory sim-se-admission
	@sh scripts/check_sim.sh se-mfg $(SE_ADMISSION_SIM) +mfg
	@sh scripts/check_sim.sh se-badrom $(SE_ADMISSION_SIM) +badrom
	@sh scripts/check_sim.sh se-corrupt $(SE_ADMISSION_SIM) +corrupt

sim-se-admission: SIM_OPT = -O2
sim-se-admission: $(SOC_SIM) $(FW_HEX) $(FW_HEX).pin | build
	$(call run-sim,se-admission,tb_se_admission,-DQUARC_SE_ADMISSION $(SOC_SIM) rtl/se/quarc_se_admission.sv tb/tb_se_admission.sv)

test-policy-soc: build/boot-v2.hex.pin
sim-policy-soc: $(SOC_SIM) build/boot-v2.hex.pin
	$(call run-sim,policy-soc,tb_policy_soc,$(SOC_SIM) tb/tb_policy_soc.sv)

sim-boot-fail-soc: $(SOC_SIM) $(FW_HEX) $(FW_HEX).pin
	$(call run-sim,boot-fail-soc,tb_boot_fail_soc,$(SOC_SIM) tb/tb_boot_fail_soc.sv)

sim-watchdog-soc: $(SOC_SIM) $(FW_HEX) $(FW_HEX).pin
	$(call run-sim,watchdog-soc,tb_watchdog_soc,$(SOC_SIM) tb/tb_watchdog_soc.sv)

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
formal: formal-se_alert formal-se_admission formal-se_enrollment formal-x25519 formal-channel_sign formal-channel_kem formal-channel formal-handshake formal-session_packets formal-session formal-gcm formal-gcm_packets formal-kem_entropy formal-rot_managed formal-rot_slots formal-rot_image formal-rot_recovery formal-policy_init formal-policy_otp formal-policy_counter formal-policy_media formal-policy_nvm formal-pmp-map formal-pmp-lock formal-keccak_schedule formal-crypto-cleanup formal-crypto_watchdog formal-crypto_service formal-crypto_mailbox formal-rot_storage formal-rot_retire formal-rot_provision formal-rot_anchors formal-rot formal-boot_policy formal-policy_store formal-kue_policy formal-lifecycle_fsm formal-rollback formal-bus_decoder formal-boot_guard formal-request formal-keccak formal-trng_health prove-rot formal-kue_compact formal-fetch-stage formal-sign-authority

# Every proof file must be reachable from make formal.
.PHONY: check-formal
check-formal:
	@$(MAKE) -nk formal 2>/dev/null | grep -o 'formal/[a-z0-9_]*[.]sby' | sort -u > build/formal-run.txt; \
	ls formal/*.sby | sort | comm -13 build/formal-run.txt - > build/formal-missing.txt; \
	if [ -s build/formal-missing.txt ]; then echo "proofs not run by make formal:"; cat build/formal-missing.txt; exit 1; fi; \
	echo "ok    every proof runs in make formal"
check-formal: | build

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

# Ibex is never patched. Only official parameters may be set.
.PHONY: check-ibex
check-ibex:
	@scripts/check_ibex.sh

test: test-host test-pack-boot $(addprefix test-,$(UNIT_TESTS)) test-cape kat $(if $(filter verilator,$(SIM)),test-leakage)
	@echo "ALL TESTS PASSED"

# Run one part of the unit tests, for example SHARD=0/4 to SHARD=3/4.
SHARD ?= 0/1
UNIT_SHARD = $(shell echo $(UNIT_TESTS) | tr ' ' '\n' | awk -v s=$(SHARD) 'BEGIN {split(s,p,"/")} NR%p[2]==p[1]')
.PHONY: test-units
test-units: $$(addprefix test-,$$(UNIT_SHARD))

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
	verilator --lint-only -Wall $(LINT_WAIVE) --top-module quarc_managed_sign -f rtl/crypto/quarc_managed_sign.f
	verilator --lint-only -Wall $(LINT_WAIVE) --top-module quarc_managed_sign "-GSharedXof=1'b1" -f rtl/crypto/quarc_managed_sign.f
	verilator --lint-only -Wall $(LINT_WAIVE) --top-module quarc_mldsa_sign -f rtl/crypto/quarc_mldsa_sign.f
	verilator --lint-only -Wall $(LINT_WAIVE) --top-module quarc_mldsa_keygen rtl/keccak.v $(MLDSA_COMMON) rtl/crypto/quarc_mldsa_keygen.sv
	verilator --lint-only -Wall $(LINT_WAIVE) --top-module quarc_mldsa_boot -f rtl/crypto/quarc_mldsa_boot.f
	verilator --lint-only -Wall $(LINT_WAIVE) --top-module quarc_mldsa_boot "-GVerifyRecovery=1'b1" -f rtl/crypto/quarc_mldsa_boot.f
	verilator --lint-only -Wall $(LINT_WAIVE) --top-module quarc_mldsa_verify rtl/keccak.v $(MLDSA_SV)
	@for t in $(LINT_TOPS); do echo "lint $$t"; \
		verilator --lint-only -Wall $(LINT_WAIVE) -DQUARC_SIM -Irtl scripts/lint.vlt \
			$(NTT_SV) $(KMASK_SV) rtl/kem_ntt.sv $(filter-out rtl/top.sv,$(SYS_SV)) rtl/drbg.sv $(wildcard rtl/*.v) --top-module $$t || exit 1; done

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
include ip/crypto/core.mk

# Optional full Crypto reference SoC, including both private generators.
SIGN_SOC_RTL := $(filter-out $(RANDOM_SV),$(MANAGED_SIGN))
SIGN_SOC_FLAGS := -DQUARC_CRYPTO -DQUARC_CRYPTO_DRBG -DQUARC_CRYPTO_SIGN
AUTH_PROFILE := crypto-sign-soc-auth-fetch
AUTH_RTL := rtl/crypto/quarc_sign_authority.sv rtl/crypto/quarc_sign_supervisor.sv
SIGN_SOC_PROFILES := crypto-sign-soc crypto-sign-soc-lane crypto-sign-soc-fetch $(AUTH_PROFILE)
build/$(AUTH_PROFILE).json sim-$(AUTH_PROFILE): $(AUTH_RTL)
build/$(AUTH_PROFILE).json sim-$(AUTH_PROFILE): private SIGN_SOC_RTL += $(AUTH_RTL)
build/$(AUTH_PROFILE).json sim-$(AUTH_PROFILE): private SIGN_SOC_FLAGS += -DQUARC_SIGN_AUTH
sim-$(AUTH_PROFILE): tb/crypto_auth_soc.svh build/soc-request.bin
build/soc-request.bin: scripts/sign_supervisor.py scripts/mldsa_boot.py | build
	python3 scripts/sign_supervisor.py --soc

FETCH_STAGE := rtl/crypto/quarc_fetch_stage.sv
LANE_XOF := rtl/crypto/quarc_mldsa_lane_xof.sv

SUPERVISOR_RTL := $(MANAGED_SIGN) $(LANE_XOF) rtl/crypto/quarc_crypto_watchdog.sv rtl/crypto/quarc_sign_supervisor.sv
SUPERVISOR_FLAGS := -DQUARC_SIGN_AUTH -DQUARC_SIGN_LANE_XOF
.PHONY: test-sign-supervisor sim-sign-supervisor
test-sign-supervisor: | build
	python3 scripts/sign_supervisor.py
	@sh scripts/check_sim.sh sign-supervisor $(MAKE) --no-print-directory sim-sign-supervisor
	python3 scripts/sign_supervisor.py --check

sim-sign-supervisor: SIM_OPT = -O2
sim-sign-supervisor: $(SUPERVISOR_RTL) tb/tb_sign_supervisor.sv rtl/crypto/mldsa_zetas.mem
	$(call run-sim,sign-supervisor,tb_sign_supervisor,$(SUPERVISOR_FLAGS) $(SUPERVISOR_RTL) tb/tb_sign_supervisor.sv)

# Compare the same lane-serial signer with and without request authentication.
.PHONY: area-sign-supervisor
area-sign-supervisor: build/managed-sign-lane.json build/sign-supervisor.json
	@set -e; for design in $^; do \
		nextpnr-ecp5 $(SIGN_ECP5) --pack-only --json $$design >$$design.pack.log 2>&1; \
		grep -HE 'TRELLIS_COMB:|TRELLIS_FF:|DP16KD:|MULT18X18D:' $$design.pack.log; \
	done

.PHONY: timing-sign-supervisor
timing-sign-supervisor: build/sign-supervisor-route.json
	python3 scripts/rot_ecp5.py --clock clk $<

build/sign-supervisor-route.json: build/sign-supervisor.json
	nextpnr-ecp5 $(SIGN_SOC_QUICK) --router2-alt-weights --json $< --report $@.tmp \
		>build/sign-supervisor-route.log 2>&1 || { tail -20 build/sign-supervisor-route.log; exit 1; }
	mv $@.tmp $@

build/sign-supervisor.json: $(SUPERVISOR_RTL) rtl/crypto/quarc_managed_sign.f rtl/crypto/mldsa_zetas.mem | build
	yosys -ql build/sign-supervisor-synth.log -p "read_verilog -sv $(SUPERVISOR_FLAGS) $(SUPERVISOR_RTL); synth_ecp5 -abc9 -top quarc_sign_supervisor -json $@.tmp; check -assert"
	mv $@.tmp $@

build/managed-sign-lane.json: $(MANAGED_SIGN) $(LANE_XOF) rtl/crypto/quarc_managed_sign.f rtl/crypto/mldsa_zetas.mem | build
	yosys -ql build/managed-sign-lane-synth.log -p "read_verilog -sv -DQUARC_SIGN_LANE_XOF $(MANAGED_SIGN) $(LANE_XOF); chparam -set SharedXof 1 quarc_managed_sign; synth_ecp5 -abc9 -top quarc_managed_sign -json $@.tmp; check -assert"
	mv $@.tmp $@

.PHONY: formal-sign-authority
formal-sign-authority:
	sby -f --sequential -j 1 formal/sign_authority.sby

.PHONY: formal-fetch-stage sim-fetch-bus test-fetch-bus test-registered-fetch
formal-fetch-stage:
	sby -f -j 1 formal/fetch_stage.sby

sim-fetch-bus: $(FETCH_STAGE) $(SRC_bus) fw/boot_crypto.hex | build
	$(call run-sim,fetch-bus,tb_bus,-DQUARC_REGISTER_FETCH $(FETCH_STAGE) $(SRC_bus))

test-fetch-bus: | build
	@sh scripts/check_sim.sh fetch-bus $(MAKE) --no-print-directory sim-fetch-bus

sign_soc_runner = $(if $(filter verilator,$(SIM)),build/vl/$(1)/Vtb_crypto_soc,vvp build/sim_$(1).vvp)
.PHONY: test-sign-policy-fault
test-sign-policy-fault: test-crypto-sign-soc-fetch
	@sh scripts/check_sim.sh sign-policy-fault $(call sign_soc_runner,crypto-sign-soc-fetch) +policy_fault

test-registered-fetch: formal-fetch-stage test-fetch-bus test-crypto-sign-soc-fetch-openssl test-crypto-sign-soc-lane-openssl
	cmp build/crypto-sign-soc-lane.bin build/crypto-sign-soc-fetch.bin

.PHONY: test-mldsa-lane-xof
test-mldsa-lane-xof: $(LANE_XOF) tb/tb_mldsa_lane_xof.sv | build
	verilator --lint-only -Wall $(LANE_XOF)
	iverilog -g2012 -s tb_mldsa_lane_xof -o build/lane-xof.vvp $^
	vvp build/lane-xof.vvp
	python3 scripts/check_lane_xof.py

.PHONY: test-managed-sign-lane sim-managed-sign-lane test-sign-lane-equivalence
sim-managed-sign-lane: $(SRC_managed-sign-shared) $(LANE_XOF) rtl/crypto/mldsa_zetas.mem
	$(call run-sim,managed-sign-lane,tb_managed_sign_shared,-DQUARC_SIGN_LANE_XOF $(SRC_managed-sign-shared) $(LANE_XOF))

test-managed-sign-lane: | build
	@sh scripts/check_sim.sh managed-sign-lane $(MAKE) --no-print-directory sim-managed-sign-lane
	python3 scripts/managed_sign.py build/managed-sign-lane.bin

test-sign-lane-equivalence: test-mldsa-lane-xof test-managed-sign-lane test-crypto-sign-soc-lane-openssl test-crypto-sign-soc-openssl
	cmp build/managed-sign-lane.bin build/crypto-sign-soc-lane.bin
	cmp build/crypto-sign-soc.bin build/crypto-sign-soc-lane.bin

SIGN_SOC_DEFINES = $(SIGN_SOC_FLAGS) $(if $(filter %-lane %-fetch,$*),-DQUARC_SIGN_LANE_XOF) $(if $(filter %-fetch,$*),-DQUARC_REGISTER_FETCH)
.PHONY: $(addprefix area-,$(SIGN_SOC_PROFILES)) $(addprefix sim-,$(SIGN_SOC_PROFILES)) $(addprefix test-,$(SIGN_SOC_PROFILES))
$(addsuffix .json,$(addprefix build/,$(SIGN_SOC_PROFILES))): build/%.json: $(ALL_SRCS) $(CRYPTO_SV) $(SIGN_SOC_RTL) $(LANE_XOF) $(FETCH_STAGE) rtl/crypto/quarc_managed_sign.f rtl/crypto/mldsa_zetas.mem fw/boot_crypto.hex fw/boot_crypto.hex.pin | build
	yosys -ql build/$*-synth.log -p "read_verilog -I rtl $(filter %.v,$(ALL_SRCS)); read_verilog -sv $(SIGN_SOC_DEFINES) -I rtl $(filter %.sv,$(ALL_SRCS)) $(CRYPTO_SV) $(SIGN_SOC_RTL) $(LANE_XOF) $(FETCH_STAGE); chparam -set IBEX_REGFILE 1 quarc_top; synth_ecp5 -abc9 -top quarc_top -json $@.tmp; check -assert; stat"
	mv $@.tmp $@

$(addprefix area-,$(SIGN_SOC_PROFILES)): area-%: build/%.json
	python3 scripts/managed_sign_area.py $<
	nextpnr-ecp5 --85k --package CABGA381 --speed 6 --out-of-context --threads 1 --pack-only \
		--ignore-loops --json $< --report build/$*-pack.json >build/$*-pack.log 2>&1 || { tail -33 build/$*-pack.log; exit 1; }
	grep -E 'TRELLIS_COMB:|TRELLIS_FF:|DP16KD:|MULT18X18D:' build/$*-pack.log

# nextpnr saves router settings in each checkpoint. Keep the unrefined
# router2 congestion experiment separate from the refined router1 flow.
SIGN_ECP5 := --85k --package CABGA381 --speed 6 --out-of-context --threads 1 --router router1 --freq 25 --seed 1
SIGN_PARALLEL_PROFILES := crypto-sign-soc-fetch $(AUTH_PROFILE)
SIGN_SOC_RUNS := $(SIGN_SOC_PROFILES) $(addsuffix -quick,$(SIGN_SOC_PROFILES)) $(addsuffix -parallel,$(SIGN_PARALLEL_PROFILES))
SIGN_SOC_QUICK := $(subst router1,router2,$(SIGN_ECP5))
SIGN_SOC_PARALLEL := $(subst --threads 1,--threads 2,$(SIGN_ECP5))
SIGN_SOC_PNR = $(if $(filter %-quick,$*),$(SIGN_SOC_QUICK),$(SIGN_ECP5)) --ignore-loops
.PHONY: $(addprefix place-,$(SIGN_SOC_RUNS)) $(addprefix timing-,$(SIGN_SOC_RUNS))
$(addprefix place-,$(SIGN_SOC_RUNS)): place-%: build/%-placed.json
	grep -E 'TRELLIS_COMB:|TRELLIS_FF:|DP16KD:|MULT18X18D:|Estimated post-place' build/$*-placement.log

# Reloading a checkpoint can change the estimated delays. Capture all three
# artifacts in one invocation so the strict SDF check sees the same placement.
define sign_soc_placement
build/$(1)-placed.json build/$(1)-placed.sdf build/$(1)-placement.log &: build/$(2).json
	nextpnr-ecp5 $(3) --ignore-loops --placer-heap-beta 0.55 $(4) --no-route \
		--json $$< --write build/$(1)-placed.json.tmp --sdf build/$(1)-placed.sdf.tmp \
		>build/$(1)-placement.log.tmp 2>&1 || { tail -20 build/$(1)-placement.log.tmp; exit 1; }
	mv build/$(1)-placement.log.tmp build/$(1)-placement.log
	mv build/$(1)-placed.sdf.tmp build/$(1)-placed.sdf
	mv build/$(1)-placed.json.tmp build/$(1)-placed.json
endef
$(foreach p,$(SIGN_SOC_PROFILES),$(eval $(call sign_soc_placement,$p,$p,$(SIGN_ECP5))))
$(foreach p,$(SIGN_SOC_PROFILES),$(eval $(call sign_soc_placement,$p-quick,$p,$(SIGN_SOC_QUICK),--no-refine)))
$(foreach p,$(SIGN_PARALLEL_PROFILES),$(eval $(call sign_soc_placement,$p-parallel,$p,$(SIGN_SOC_PARALLEL),--parallel-refine)))

$(addsuffix -route.json,$(addprefix build/,$(SIGN_SOC_RUNS))): build/%-route.json: build/%-placed.json
	nextpnr-ecp5 $(SIGN_SOC_PNR) --no-pack --no-place --json $< --report $@.tmp \
		>build/$*-route.log 2>&1 || { tail -20 build/$*-route.log; exit 1; }
	mv $@.tmp $@

$(addprefix timing-,$(SIGN_SOC_RUNS)): timing-%: build/%-route.json
	python3 scripts/rot_ecp5.py --clock clk_25mhz $<

# Reuse the refined placement, overriding only the checkpoint's saved router.
build/route2/%/report.json: build/crypto-sign-soc-%-fetch-parallel-placed.json
	mkdir -p $(@D)/previous
	@for file in $@ $@.tmp $(@D)/routed.json $(@D)/route.log; do \
		if test -f "$$file"; then mv "$$file" $(@D)/previous/ || exit 1; fi; \
	done
	sed '1,50s/"router": "router1"/"router": "router2"/' $< >$(@D)/input.json
	head -50 $(@D)/input.json | grep -q '"router": "router2"'
	nextpnr-ecp5 $(subst router1,router2,$(SIGN_SOC_PARALLEL)) --router2-alt-weights \
		--router2-heatmap $(@D)/map --ignore-loops --no-pack --no-place \
		--json $(@D)/input.json --report $@.tmp --write $(@D)/routed.json \
		>$(@D)/route.log 2>&1 || { tail -20 $(@D)/route.log; exit 1; }
	mv $@.tmp $@

.PHONY: timing-auth-fetch
timing-auth-fetch: timing-%-fetch: build/route2/%/report.json
	python3 scripts/rot_ecp5.py --clock clk_25mhz $<

# Inspect the placed design even if routing has not finished.
.PHONY: $(addprefix path-,$(SIGN_SOC_RUNS))
$(addprefix path-,$(SIGN_SOC_RUNS)): path-%: build/%-placed.json build/%-placed.sdf build/%-placement.log
	python3 scripts/placement_path.py build/$*-placed.sdf build/$*-placement.log --budget-ps 40000

# Compare the same seed-1 region against two independent placement seeds.
# Keep these checkpoints separate from routing and board targets.
IBEX_TRIAL_PNR = $(SIGN_SOC_QUICK) --ignore-loops --placer-heap-beta 0.55 --no-refine --no-route
build/locality:
	mkdir -p $@

build/locality/%-region.json: build/crypto-sign-soc-%-quick-placed.json build/crypto-sign-soc-%-quick-placed.sdf \
    build/crypto-sign-soc-%-quick-placement.log scripts/ibex_locality.py scripts/placement_path.py | build/locality
	python3 scripts/placement_path.py $(word 2,$^) $(word 3,$^) >build/locality/$*-source-path.log
	python3 scripts/ibex_locality.py $< $@ --from-sdf $(word 2,$^)

define place-ibex-baseline
	nextpnr-ecp5 $(subst --seed 1,--seed $(1),$(IBEX_TRIAL_PNR)) --json $< --write $@.tmp \
		>$(@:.json=.log) 2>&1 || { tail -20 $(@:.json=.log); exit 1; }
	mv $@.tmp $@
endef

build/locality/%-2.json: build/crypto-sign-soc-%.json | build/locality
	$(call place-ibex-baseline,2)

build/locality/%-3.json: build/crypto-sign-soc-%.json | build/locality
	$(call place-ibex-baseline,3)

define place-ibex-region
	QUARC_IBEX_REGION=build/locality/$*-region.json nextpnr-ecp5 $(subst --seed 1,--seed $(1),$(IBEX_TRIAL_PNR)) \
		--pre-place scripts/ibex_region.py --json $< --write $@.tmp \
		>$(@:.json=.log) 2>&1 || { tail -20 $(@:.json=.log); exit 1; }
	mv $@.tmp $@
endef

build/locality/%-region1.json: build/crypto-sign-soc-%.json build/locality/%-region.json scripts/ibex_region.py
	$(call place-ibex-region,1)

build/locality/%-region2.json: build/crypto-sign-soc-%.json build/locality/%-region.json scripts/ibex_region.py
	$(call place-ibex-region,2)

build/locality/%-region3.json: build/crypto-sign-soc-%.json build/locality/%-region.json scripts/ibex_region.py
	$(call place-ibex-region,3)

# Direct fetch stalled during legalization with the seed-2 region.
# Keep its unconstrained measurement and use seed 3 for a second pair.
.PHONY: locality-lane locality-fetch
locality-lane: build/locality/lane-3.json build/locality/lane-region3.json
locality-fetch: build/locality/fetch-region2.json
locality-lane locality-fetch: locality-%: build/locality/%-region.json build/locality/%-2.json build/locality/%-region1.json
	python3 scripts/ibex_locality.py build/locality/$*-region1.json build/locality/$*-region.json
	python3 scripts/ibex_locality.py build/locality/$*-region$(if $(filter lane,$*),3,2).json build/locality/$*-region.json
	grep 'Estimated post-place' build/crypto-sign-soc-$*-quick-placement.log $(patsubst %.json,%.log,$(filter-out %-region.json,$^))

$(addprefix sim-,$(SIGN_SOC_PROFILES)): SIM_OPT = -O2
$(addprefix sim-,$(SIGN_SOC_PROFILES)): sim-%: tb/crypto_fetch.svh tb/crypto_sign_soc.svh $(SOC_SIM) $(CRYPTO_SV) $(SIGN_SOC_RTL) $(LANE_XOF) $(FETCH_STAGE) tb/tb_crypto_soc.sv fw/boot_crypto.hex fw/boot_crypto.hex.pin rtl/crypto/mldsa_zetas.mem
	$(call run-sim,$*,tb_crypto_soc,$(SIGN_SOC_DEFINES) $(SOC_SIM) $(CRYPTO_SV) $(SIGN_SOC_RTL) $(LANE_XOF) $(FETCH_STAGE) tb/tb_crypto_soc.sv)

$(addprefix test-,$(SIGN_SOC_PROFILES)): test-%: check-pmp-boot | build
	@sh scripts/check_sim.sh $* $(MAKE) --no-print-directory sim-$*

.PHONY: $(addsuffix -openssl,$(addprefix test-,$(SIGN_SOC_PROFILES)))
test-$(AUTH_PROFILE)-openssl: test-$(AUTH_PROFILE)
	python3 scripts/sign_supervisor.py --soc --check
	@sh scripts/check_sim.sh auth-retirement $(call sign_soc_runner,$(AUTH_PROFILE)) +retire
$(addsuffix -openssl,$(addprefix test-,$(filter-out $(AUTH_PROFILE),$(SIGN_SOC_PROFILES)))): test-%-openssl: test-%
	python3 scripts/managed_sign.py build/$*.bin

.PHONY: package-channel test-channel-package
package-channel:
	python3 scripts/package_channel.py

test-channel-package:
	python3 scripts/package_channel.py --test

.PHONY: package-crypto test-crypto-package package-se-reference test-se-reference-package
package-crypto:
	python3 scripts/package_crypto_core.py

test-crypto-package:
	python3 scripts/package_crypto_core.py --test

package-se-reference:
	python3 scripts/package_crypto.py

test-se-reference-package:
	python3 scripts/package_crypto.py --test

.PHONY: timing-mldsa-boot timing-mldsa-recovery
timing-mldsa-boot timing-mldsa-recovery: timing-%: build/%-route.json
	python3 scripts/rot_ecp5.py --clock clk_i $<

build/mldsa-boot.json build/mldsa-recovery.json build/mldsa-rotation.json: build/%.json: $(MLDSA_BOOT) rtl/crypto/quarc_mldsa_boot.f rtl/crypto/mldsa_zetas.mem | build
	yosys -ql build/$*-synth.log -p "read_verilog -sv $(MLDSA_BOOT); chparam -set VerifyRecovery $(if $(filter mldsa-boot,$*),0,1) -set VerifyRetirement $(if $(filter mldsa-rotation,$*),1,0) quarc_mldsa_boot; synth_ecp5 -top quarc_mldsa_boot -json $@.tmp; check -assert"
	mv $@.tmp $@

SIGN_PROFILES := managed-sign managed-sign-shared
.PHONY: $(addprefix area-,$(SIGN_PROFILES)) $(addprefix place-,$(SIGN_PROFILES)) \
        $(addprefix timing-,$(SIGN_PROFILES)) $(addsuffix -quick,$(addprefix timing-,$(SIGN_PROFILES)))
$(addprefix area-,$(SIGN_PROFILES)): area-%: build/%.json
	python3 scripts/managed_sign_area.py $<

# Save the unrefined placement separately from full timing runs. nextpnr
# preserves the router setting in the checkpoint, including on reload.
$(addprefix place-,$(SIGN_PROFILES)): place-%: build/%-placed.json
	grep -E 'TRELLIS_COMB:|TRELLIS_FF:|DP16KD:|MULT18X18D:|Estimated post-place' build/$*-placement.log

build/managed-sign-placed.json build/managed-sign-shared-placed.json: build/%-placed.json: build/%.json
	nextpnr-ecp5 $(SIGN_ECP5) --no-refine --no-route $(if $(filter managed-sign-shared,$*),--placer-heap-beta 0.55) \
		--json $< --write $@.tmp --report build/$*-placement.json >build/$*-placement.log 2>&1 || { tail -20 build/$*-placement.log; exit 1; }
	mv $@.tmp $@

timing-managed-sign-quick timing-managed-sign-shared-quick: timing-%-quick: build/%-quick-route.json
	python3 scripts/rot_ecp5.py --clock clk $<

build/managed-sign-quick-route.json build/managed-sign-shared-quick-route.json: build/%-quick-route.json: build/%-placed.json
	nextpnr-ecp5 $(SIGN_ECP5) --no-pack --no-place --json $< --report $@.tmp \
		>build/$*-quick-route.log 2>&1 || { tail -20 build/$*-quick-route.log; exit 1; }
	mv $@.tmp $@

# Retain the refined placement so routing can be retried independently.
build/managed-sign-shared-refined.json: build/managed-sign-shared.json
	nextpnr-ecp5 $(SIGN_ECP5) --placer-heap-beta 0.55 --no-route --json $< --write $@.tmp \
		>build/managed-sign-shared-refined.log 2>&1 || { tail -20 build/managed-sign-shared-refined.log; exit 1; }
	mv $@.tmp $@

build/managed-sign-shared-route.json: build/managed-sign-shared-refined.json
	nextpnr-ecp5 $(SIGN_ECP5) --no-pack --no-place --json $< --report $@.tmp \
		>build/managed-sign-shared-route.log 2>&1 || { tail -20 build/managed-sign-shared-route.log; exit 1; }
	mv $@.tmp $@

build/managed-sign.json build/managed-sign-shared.json: build/%.json: $(MANAGED_SIGN) rtl/crypto/quarc_managed_sign.f rtl/crypto/mldsa_zetas.mem | build
	yosys -ql build/$*-synth.log -p "read_verilog -sv $(MANAGED_SIGN); chparam -set SharedXof $(if $(filter managed-sign-shared,$*),1,0) quarc_managed_sign; synth_ecp5 -top quarc_managed_sign -json $@.tmp; check -assert; stat"
	mv $@.tmp $@

.PHONY: timing-mldsa-verify test-mldsa-openssl
test-mldsa-openssl: test-mldsa-verify
	python3 scripts/mldsa_openssl.py
	$(if $(filter verilator,$(SIM)),build/vl/mldsa-verify/Vtb_mldsa_verify,vvp build/sim_mldsa-verify.vvp) +openssl

build/mldsa-verify.json: rtl/keccak.v $(MLDSA_SV) rtl/crypto/mldsa_zetas.mem | build
	yosys -ql build/mldsa-verify-synth.log -p "read_verilog -sv $(filter %.v %.sv,$^); synth_ecp5 -top quarc_mldsa_verify -json $@.tmp; check -assert"
	mv $@.tmp $@

.PHONY: timing-channel timing-packets timing-session timing-x25519 timing-gcm timing-key-record timing-persistent-kem timing-otp-kem timing-managed-kem
build/managed-kem.json: $(NTT_V) $(KEM_NTT_V) $(KMASK_V) $(MANAGED_KEM_SV) | build
	yosys -ql build/managed-kem-synth.log -p "read_verilog -I rtl $(filter %.v,$^); read_verilog -sv -I rtl $(MANAGED_KEM_SV); synth_ecp5 -top quarc_managed_kem -json $@.tmp; check -assert; stat"
	mv $@.tmp $@

build/otp-kem.json: $(NTT_V) $(KEM_NTT_V) $(KMASK_V) $(OTP_KEM_SV) | build
	yosys -ql build/otp-kem-synth.log -p "read_verilog -I rtl $(filter %.v,$^); read_verilog -sv -I rtl $(OTP_KEM_SV); synth_ecp5 -top quarc_otp_kem -json $@.tmp; check -assert; stat"
	mv $@.tmp $@

build/persistent-kem.json: $(NTT_V) $(KEM_NTT_V) $(KMASK_V) $(PERSISTENT_KEM_SV) | build
	yosys -ql build/persistent-kem-synth.log -p "read_verilog -I rtl $(filter %.v,$^); read_verilog -sv -I rtl $(PERSISTENT_KEM_SV); synth_ecp5 -top quarc_persistent_kem -json $@.tmp; check -assert; stat"
	mv $@.tmp $@

build/key-record.json: $(KEY_RECORD_SV) | build
	yosys -ql build/key-record-synth.log -p "read_verilog -sv $^; synth_ecp5 -top quarc_key_record -json $@.tmp; check -assert; stat"
	mv $@.tmp $@

build/channel-route.json build/packets-route.json build/session-route.json build/x25519-route.json build/gcm-route.json build/key-record-route.json build/persistent-kem-route.json build/otp-kem-route.json build/managed-kem-route.json build/managed-sign-route.json build/mldsa-verify-route.json build/mldsa-boot-route.json build/mldsa-recovery-route.json: build/%-route.json: build/%.json
	nextpnr-ecp5 --85k --package CABGA381 --speed 6 --out-of-context --threads 1 \
		--router router1 --freq 25 --seed $(if $(filter persistent-kem mldsa-boot mldsa-recovery,$*),2,1) --json $< --report $@.tmp \
		>build/$*-route.log 2>&1 || { tail -20 build/$*-route.log; exit 1; }
	mv $@.tmp $@

timing-channel timing-packets timing-session timing-x25519 timing-gcm timing-key-record timing-persistent-kem timing-otp-kem timing-managed-kem timing-managed-sign timing-managed-sign-shared timing-mldsa-verify: timing-%: build/%-route.json
	python3 scripts/rot_ecp5.py --clock clk $<

# Board-only lab fixture, excluded from the reusable IP packages.
ULX_CRYPTO := boards/ulx3s_crypto.sv
ULX_LAB := ulx3s-managed-kem ulx3s-crypto-sign ulx3s-crypto-auth
ULX_SIGN_FLAGS := $(SIGN_SOC_FLAGS) -DQUARC_SIGN_LANE_XOF -DQUARC_REGISTER_FETCH
ULX_SIGN_RTL := $(CRYPTO_SV) $(SIGN_SOC_RTL) $(LANE_XOF) $(FETCH_STAGE) $(ULX_CRYPTO)
ULX_SIGN_DEPS := $(ULX_SIGN_RTL) fw/boot_crypto.hex fw/boot_crypto.hex.pin rtl/crypto/mldsa_zetas.mem
build/ulx3s-anchor.mem build/ulx3s-proof.mem &: build/soc-request.bin scripts/sign_supervisor.py
	python3 scripts/sign_supervisor.py --board

ULX_SIGN_TESTS := test-ulx3s-crypto-sign test-ulx3s-crypto-auth
ULX_SIGN_NETLISTS := build/ulx3s-crypto-sign.json build/ulx3s-crypto-auth.json
test-ulx3s-crypto-auth build/ulx3s-crypto-auth.json: $(AUTH_RTL) build/ulx3s-anchor.mem build/ulx3s-proof.mem
test-ulx3s-crypto-auth build/ulx3s-crypto-auth.json: private ULX_SIGN_FLAGS += -DQUARC_SIGN_AUTH
test-ulx3s-crypto-auth build/ulx3s-crypto-auth.json: private ULX_SIGN_RTL += $(AUTH_RTL)

.PHONY: $(ULX_SIGN_TESTS)
$(ULX_SIGN_TESTS): SIM_OPT = -O2
$(ULX_SIGN_TESTS): test-%: $(ULX_SIGN_DEPS) $(SOC_SIM) tb/tb_ulx3s_crypto.sv
	$(call run-sim,$*,tb_ulx3s_crypto,$(ULX_SIGN_FLAGS) $(SOC_SIM) $(ULX_SIGN_RTL) tb/tb_ulx3s_crypto.sv)
	$(if $(filter ulx3s-crypto-auth,$*),python3 scripts/sign_supervisor.py --board --check)
	set -e; for fault in sign_fault $(if $(filter ulx3s-crypto-auth,$*),sign_alarm); do \
		$(if $(filter verilator,$(SIM)),build/vl/$*/Vtb_ulx3s_crypto,vvp build/sim_$*.vvp) +$$fault; \
	done

$(ULX_SIGN_NETLISTS): build/%.json: $(ULX_SIGN_DEPS) $(ALL_SRCS)
	yosys -ql build/$*-synth.log -p "read_verilog -I rtl $(filter %.v,$(ALL_SRCS)); read_verilog -sv $(ULX_SIGN_FLAGS) -I rtl $(filter %.sv,$(ALL_SRCS)) $(ULX_SIGN_RTL); synth_ecp5 -abc9 -top ulx3s_crypto -json $@.tmp; check -assert"
	mv $@.tmp $@

ULX_PROFILES := ulx3s-crypto ulx3s-crypto-drbg ulx3s-crypto-retained ulx3s-crypto-fram
test-ulx3s-crypto-fram build/ulx3s-crypto-fram.json: $(FRAM_KUE_SV)
test-ulx3s-crypto-fram: tb/tb_ulx3s_crypto_fram.sv
ULX_RETAIN := rtl/crypto/quarc_retained_slot.sv rtl/crypto/quarc_retained_kue.sv
ULX_SRCS = $(CRYPTO_SV) $(if $(findstring -retained,$@),$(ULX_RETAIN)) $(if $(findstring -fram,$@),$(FRAM_KUE_SV))
test-ulx3s-crypto-retained build/ulx3s-crypto-retained.json: $(ULX_RETAIN)
ULX_CRYPTO_FLAGS = -DQUARC_CRYPTO $(if $(filter-out test-ulx3s-crypto build/ulx3s-crypto.json,$@),-DQUARC_CRYPTO_DRBG) \
    $(if $(or $(findstring -retained,$@),$(findstring -fram,$@)),-DQUARC_CRYPTO_RETAIN) $(if $(findstring -fram,$@),-DQUARC_CRYPTO_FRAM)
ULX_BENCH = tb_ulx3s_crypto$(if $(findstring -fram,$@),_fram)
ULX_FAULTS = $(if $(findstring -fram,$@),erase_error corrupt write_denied readback_error warm_cut,bad_status timeout download_error upload_error $(if $(findstring -retained,$@),restore_timeout rma alarm scrub_error))
ULX_TESTS := $(addprefix test-,$(ULX_PROFILES))
.PHONY: $(ULX_TESTS)
$(ULX_TESTS): SIM_OPT = -O2
$(ULX_TESTS): $(SOC_SIM) $(CRYPTO_SV) $(ULX_CRYPTO) fw/boot_crypto.hex fw/boot_crypto.hex.pin | build
	$(call run-sim,$(@:test-%=%),$(ULX_BENCH),$(ULX_CRYPTO_FLAGS) $(SOC_SIM) $(ULX_SRCS) $(ULX_CRYPTO) tb/$(ULX_BENCH).sv)
	set -e; for fault in $(ULX_FAULTS); do \
		$(if $(filter verilator,$(SIM)),build/vl/$(@:test-%=%)/V$(ULX_BENCH),vvp build/sim_$(@:test-%=%).vvp) +$$fault; \
	done

$(addprefix build/,$(addsuffix .json,$(ULX_PROFILES))): $(ALL_SRCS) $(CRYPTO_SV) $(ULX_CRYPTO) fw/boot_crypto.hex fw/boot_crypto.hex.pin | build
	yosys -ql $(basename $@)-synth.log -p "read_verilog -I rtl $(filter %.v,$(ALL_SRCS)); read_verilog -sv $(ULX_CRYPTO_FLAGS) -I rtl $(filter %.sv,$(ALL_SRCS)) $(ULX_SRCS) $(ULX_CRYPTO); synth_ecp5 -abc9 -top ulx3s_crypto -json $@.tmp"
	mv $@.tmp $@

ULX_CRYPTO_SEEDS ?= 1
ULX_CLOCK = '$$glbnet$$clk_25mhz$$TRELLIS_IO_IN'

# Publish a pair only when routing and the independent clock check pass.
ULX_ROUTER := --threads 1 --router router1
define route-ulx-crypto
	nextpnr-ecp5 --85k --package CABGA381 --speed 6 $(ULX_ROUTER) \
		--seed $* --freq 25 --ignore-loops --json $< --lpf $(word 2,$^) \
		--textcfg $(basename $@).config.tmp --report $(basename $@).json.tmp \
		>$(basename $@).log 2>&1 || { tail -20 $(basename $@).log; exit 1; }
	python3 scripts/rot_ecp5.py --clock $(ULX_CLOCK) $(basename $@).json.tmp
	mv $(basename $@).config.tmp $(basename $@).config
	mv $(basename $@).json.tmp $(basename $@).json
endef
define ulx-sign-route
build/$(1)-seed%.json build/$(1)-seed%.config: private ULX_ROUTER := --threads 2 --parallel-refine --placer-heap-beta 0.55 --router router2 --router2-alt-weights
build/$(1)-seed%.json build/$(1)-seed%.config &: build/$(1).json boards/ulx3s.lpf scripts/check_entropy_rings.py
	python3 scripts/check_entropy_rings.py $$<
	$$(route-ulx-crypto)
endef
$(foreach p,ulx3s-crypto-sign ulx3s-crypto-auth,$(eval $(call ulx-sign-route,$p)))
build/ulx3s-crypto-seed%.json build/ulx3s-crypto-seed%.config &: build/ulx3s-crypto.json boards/ulx3s.lpf
	$(route-ulx-crypto)
build/ulx3s-crypto-fram-seed%.json build/ulx3s-crypto-fram-seed%.config &: build/ulx3s-crypto-fram.json build/se-fram.lpf
	$(route-ulx-crypto)
build/ulx3s-crypto-retained-seed%.json build/ulx3s-crypto-retained-seed%.config &: build/ulx3s-crypto-retained.json boards/ulx3s.lpf
	$(route-ulx-crypto)
build/ulx3s-crypto-drbg-seed%.json build/ulx3s-crypto-drbg-seed%.config &: build/ulx3s-crypto-drbg.json boards/ulx3s.lpf
	$(route-ulx-crypto)

ULX_MANAGED := $(MANAGED_KEM_SV) rtl/lifecycle.sv rtl/policy_store.sv boards/ulx3s_managed_kem.sv
.PHONY: test-ulx3s-managed-kem
test-ulx3s-managed-kem: $(NTT_SIM) $(KEM_NTT_SIM) $(KMASK_SIM) $(ULX_MANAGED) tb/tb_ulx3s_managed_kem.sv kat/kem_private.mem | build
	$(call run-sim,ulx3s-managed-kem,tb_ulx3s_managed_kem,$(filter %.sv %.v,$^))
	$(if $(filter verilator,$(SIM)),build/vl/ulx3s-managed-kem/Vtb_ulx3s_managed_kem,vvp build/sim_ulx3s-managed-kem.vvp) +corrupt

build/ulx3s-managed-kem.json: $(NTT_V) $(KEM_NTT_V) $(KMASK_V) $(ULX_MANAGED) kat/kem_private.mem | build
	yosys -ql build/ulx3s-managed-kem-synth.log -p "read_verilog -I rtl $(filter %.v,$^); read_verilog -sv -I rtl $(ULX_MANAGED); synth_ecp5 -abc9 -top ulx3s_managed_kem -json $@.tmp; check -assert"
	mv $@.tmp $@
build/ulx3s-managed-kem-seed%.json build/ulx3s-managed-kem-seed%.config &: build/ulx3s-managed-kem.json build/se-fram.lpf
	$(route-ulx-crypto)

.PHONY: $(addprefix timing-,$(ULX_PROFILES) $(ULX_LAB)) $(addprefix bitstream-,$(ULX_PROFILES) $(ULX_LAB))
$(addprefix timing-,$(ULX_PROFILES) $(ULX_LAB)): timing-%: $(foreach seed,$(ULX_CRYPTO_SEEDS),build/%-seed$(seed).json)
	python3 scripts/rot_ecp5.py --clock $(ULX_CLOCK) $^

# The lab images always use seed 1. Timing sweeps never replace them.
$(addprefix bitstream-,$(ULX_PROFILES) $(ULX_LAB)): bitstream-%: build/%-seed1.config build/%-seed1.json
	python3 scripts/rot_ecp5.py --clock $(ULX_CLOCK) $(word 2,$^)
	ecppack $< build/$*.bit.tmp
	mv build/$*.bit.tmp build/$*.bit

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
test-rot-otp-boot: ROT_BOOT_ARGS = +restore
test-rot-otp-boot: ROT_BOOT_FLAGS = -DQUARC_COMBINED -DQUARC_BOOT_OTP -DPOLICY_COUNTER \
	-f $(ROT_COUNTER_LIST) -f rtl/rot/quarc_policy_otp.f tb/rot_policy_device.sv
test-rot-confirm: ROT_BOOT_ARGS = +confirm
test-rot-restore: ROT_BOOT_ARGS = +restore
test-rot-sram-boot: test-rot-sram
test-rot-sram-boot: ROT_BOOT_FLAGS = -DQUARC_COMBINED -DQUARC_ROT_STAGING_MACRO asic/rot/sky130_staging.sv build/asic-rot-sram32/model.v
test-rot-sram-boot test-rot-combined-boot: ROT_BOOT_ARGS = +repair-nor
test-rot-combined-boot: ROT_BOOT_FLAGS = -DQUARC_COMBINED
test-rot-nor-boot: ROT_BOOT_ARGS = +repair-nor
test-rot-repair-boot: ROT_BOOT_ARGS = +repair
.PHONY: test-rot-otp-boot test-rot-boot test-rot-confirm test-rot-restore test-rot-repair-boot test-rot-nor-boot test-rot-combined-boot test-rot-sram-boot
test-rot-otp-boot test-rot-boot test-rot-confirm test-rot-restore test-rot-repair-boot test-rot-nor-boot test-rot-combined-boot test-rot-sram-boot: rot-boot-rom $(IBEX_V)
	@mkdir -p build/vl/$(@:test-%=%)
	verilator --binary --timing -j 1 -Wno-fatal -Wno-lint -Wno-style \
		-Wno-PINMISSING -Wno-TIMESCALEMOD -DQUARC_SIM \
		$(ROT_BOOT_FLAGS) --top-module tb_rot_boot -Mdir build/vl/$(@:test-%=%) \
		-f rtl/rot/quarc_rot_managed.f -f rtl/rot/quarc_rot_slots.f \
		-f rtl/rot/quarc_rot_image.f rtl/rot/quarc_rom_response.sv \
		rtl/rot/quarc_rot_recovery.sv rtl/rot/quarc_rot_health.sv rtl/rot/quarc_rot_fallback.sv rtl/rot/quarc_rot_repair.sv \
		-f rtl/rot/quarc_rot_flash.f -f rtl/rot/quarc_rot_nor.f rtl/rot/quarc_rot_boot.sv tb/rot_nor_device.sv \
		$(IBEX_V) tb/rot_rom_cpu.sv tb/tb_rot_boot.sv
	build/vl/$(@:test-%=%)/Vtb_rot_boot $(ROT_BOOT_ARGS)

.PHONY: rot-boot-rom
rot-boot-rom: | build
	cargo build --locked --release -j1 --manifest-path fw/rot-rom/Cargo.toml \
		--features handoff --target-dir "$(ROT_CARGO)-handoff" --target $(ROT_TARGET)
	$(ROT_PYTHON) tb/test_rot_rom.py "$(ROT_CARGO)-handoff/$(ROT_TARGET)/release/quarc-rot-rom" --handoff

# Standalone SE lab configuration with dedicated SPI F-RAM and modeled OTP.
SE_FRAM_SV := rtl/rot/quarc_policy_nvm.sv $(strip $(file <$(ROT_COUNTER_LIST))) boards/ulx3s_policy.sv
.PHONY: bitstream-se-fram test-se-fram
build/se-fram.json: $(ALL_SRCS) $(SE_FRAM_SV) $(ROT_COUNTER_LIST) build/boot-v2.hex build/boot-v2.hex.pin | build
	yosys -ql build/se-fram-synth.log -p "read_verilog -I rtl $(filter %.v,$(ALL_SRCS)); read_verilog -sv -DQUARC_SE_FRAM -I rtl $(filter %.sv,$(ALL_SRCS)) $(SE_FRAM_SV); chparam -set IBEX_REGFILE 1 quarc_top; synth_ecp5 -abc9 -top quarc_top -json $@.tmp"
	mv $@.tmp $@

build/se-fram.lpf: boards/ulx3s.lpf boards/ulx3s_policy.lpf | build
	cat $^ > $@

build/se-fram-seed%.json build/se-fram-seed%.config &: build/se-fram.json build/se-fram.lpf
	nextpnr-ecp5 --85k --package CABGA381 --speed 6 --threads 1 --router router1 \
		--seed $* --freq 25 --ignore-loops --json $< --lpf build/se-fram.lpf \
		--textcfg $(basename $@).config.tmp --report $(basename $@).json.tmp \
		>$(basename $@).log 2>&1 || { tail -20 $(basename $@).log; exit 1; }
	python3 scripts/rot_ecp5.py --clock $(ULX_CLOCK) $(basename $@).json.tmp
	mv $(basename $@).config.tmp $(basename $@).config
	mv $(basename $@).json.tmp $(basename $@).json

SE_FRAM_SEED ?= 1
bitstream-se-fram: build/se-fram-seed$(SE_FRAM_SEED).config build/se-fram-seed$(SE_FRAM_SEED).json build/se-fram.bin
	python3 scripts/rot_ecp5.py --clock $(ULX_CLOCK) $(word 2,$^)
	ecppack $< build/se-fram.bit.tmp
	mv build/se-fram.bit.tmp build/se-fram.bit

build/se-fram.bin build/se-fram.mem &: scripts/se_fram_fixture.py | build
	python3 scripts/se_fram_fixture.py

test-se-fram: $(SOC_SIM) $(SE_FRAM_SV) build/boot-v2.hex build/boot-v2.hex.pin build/se-fram.mem tb/policy_fram_device.svh | build
	$(call run-sim,se-fram,tb_se_fram,-DQUARC_SE_FRAM -DPOLICY_COUNTER $(SOC_SIM) $(SE_FRAM_SV) tb/tb_se_fram.sv)

.PHONY: synth-asic-rot-counter check-asic-rot-counter sta-asic-rot-counter
synth-asic-rot-counter:
	scripts/asic_rot.sh synth-counter
check-asic-rot-counter:
	scripts/asic_rot.sh counter
sta-asic-rot-counter:
	scripts/asic_rot.sh sta-counter
.PHONY: render-asic-rot-counter
render-asic-rot-counter:
	scripts/asic_rot.sh render-counter

.PHONY: sweep-asic-rot
sweep-asic-rot:
	@for profile in mc managed nor boot counter; do scripts/asic_rot.sh sweep-$$profile || exit 1; done

# Pre-layout logic estimate. Retain large arrays without macro bindings.
SE_AREA_LIB := build/asic-rot-counter/corners/sky130_fd_sc_hd__tt_025C_1v80.lib
.PHONY: estimate-asic-se estimate-asic-se-compact
estimate-asic-se: private SE_AREA_DIR := build/se-area
estimate-asic-se-compact: private SE_AREA_DIR := build/se-area-compact
estimate-asic-se-compact: private SE_AREA_PARAMS := chparam -set Compact 1 quarc_top;
.PHONY: estimate-asic-se-sram
SE_SRAM_DIR := build/asic-rot-sram32
SE_SRAM_NAME := sky130_sram_2kbyte_1rw1r_32x512_8
SE_NTT_NAME := sky130_sram_1kbyte_1rw1r_32x256_8
SE_ARRAY_COUNT := 13
estimate-asic-se-sram: private SE_EXCLUDE := -dont_use sky130_fd_sc_hd__probe* -dont_use sky130_fd_sc_hd__lpflow*
estimate-asic-se-sram: private SE_AREA_DIR := build/se-area-sram
estimate-asic-se-sram: private SE_AREA_PARAMS := chparam -set OmitSlotZero 1 quarc_top;
estimate-asic-se-sram: private SE_ARRAY_COUNT := 0
estimate-asic-se-sram: private SE_MACRO_LIB := read_liberty -lib $(SE_SRAM_DIR)/views/$(SE_SRAM_NAME)_TT_1p8V_25C.lib; read_liberty -lib build/se-ntt/$(SE_NTT_NAME)_TT_1p8V_25C.lib;
estimate-asic-se-sram: private SE_MACRO_RTL := -overwrite -DQUARC_SE_SKY130 asic/se/sky130_ntt.sv asic/se/sky130_bank.sv asic/se/sky130_kem.sv
estimate-asic-se-sram: private SE_MACRO_CHECK := select -assert-count 35 t:$(SE_SRAM_NAME); select -assert-count 8 t:$(SE_NTT_NAME);
# Only the digital floorplan exports the two analog noise sources as pins.
estimate-asic-se-sram: private SE_NETLIST := expose -evert t:noise_source; select -assert-none t:noise_source; write_verilog -noattr -noexpr -nohex $(abspath build/se-area-sram)/digital.v;
estimate-asic-se-sram: check-se-sram-views
.PHONY: check-se-sram-views se-ntt-views
se-ntt-views:
	scripts/se_ntt_views.sh
check-se-sram-views: se-ntt-views
	@cd $(SE_SRAM_DIR)/views && sha256sum -c ../../../asic/rot/sram.sha256

estimate-asic-se estimate-asic-se-compact estimate-asic-se-sram: $(ALL_SRCS) $(SE_FRAM_SV) build/boot-v2.hex build/boot-v2.hex.pin | build
	@mkdir -p $(SE_AREA_DIR)
	@test -f $(SE_AREA_LIB) || { echo "Run make synth-asic-rot-counter to prepare Liberty files"; exit 1; }
	@grep 'tt_025C_1v80.lib' asic/rot/corners.sha256 | (cd build/asic-rot-counter/corners && sha256sum -c -)
	yosys -ql $(SE_AREA_DIR)/coarse.log -p '$(SE_MACRO_LIB) read_verilog -I rtl $(filter %.v,$(ALL_SRCS)); read_verilog -sv -DQUARC_SE_FRAM -I rtl $(SE_MACRO_RTL) $(filter-out rtl/noise_source.sv,$(filter %.sv,$(ALL_SRCS))) $(SE_FRAM_SV) asic/se/noise_stub.sv; $(SE_AREA_PARAMS) synth -flatten -top quarc_top -run :fine; write_rtlil $(SE_AREA_DIR)/coarse.il'
	yosys -ql $(SE_AREA_DIR)/map.log -p 'read_rtlil $(SE_AREA_DIR)/coarse.il; memory_map t:$$mem_v2 r:SIZE<256 r:WR_PORTS=0 %u %i; opt -full; select -list t:$$mem_v2; select -assert-count $(SE_ARRAY_COUNT) t:$$mem_v2; $(SE_MACRO_CHECK) write_json $(SE_AREA_DIR)/arrays.json; techmap; opt -fast; dfflibmap -liberty $(SE_AREA_LIB); abc $(SE_EXCLUDE) -script asic/se/area.abc -liberty $(SE_AREA_LIB); clean; stat -top quarc_top -liberty $(SE_AREA_LIB); $(SE_NETLIST)'
	@grep -E 'Chip area|Area for cell type' $(SE_AREA_DIR)/map.log
	python3 scripts/se_area.py $(SE_AREA_DIR)

.PHONY: test-se-compact
test-se-compact: $(KAT_VEC) $(SOC_SIM) $(SE_FRAM_SV) build/boot-v2.hex build/boot-v2.hex.pin build/se-fram.mem tb/policy_fram_device.svh | build
	$(call run-sim,kue-compact,tb_kue,-DQUARC_SE_COMPACT $(SRC_kue))
	$(call run-sim,bus-compact,tb_bus,-DQUARC_SE_COMPACT $(SRC_bus))
	$(call run-sim,kem-private-compact,tb_kem_private,-DQUARC_SE_COMPACT $(SRC_kem-private))
	$(call run-sim,se-compact,tb_se_fram,-DQUARC_SE_COMPACT -DQUARC_SE_FRAM -DPOLICY_COUNTER $(SOC_SIM) $(SE_FRAM_SV) tb/tb_se_fram.sv)

# Replace the inferred memory primitive only in the SKY130 simulation.
build/se-ntt/ntt.v: $(NTT_V)
	@mkdir -p $(@D)
	sed '/^module prim_ram_1r1w /,/^endmodule/d' $< > $@

SE_NTT_SIM := asic/se/sky130_kem.sv asic/se/sky130_ntt.sv build/se-ntt/model.v
SE_NTT_CORE := $(if $(filter icarus,$(SIM)),build/se-ntt/ntt.v,$(filter-out rtl/prim_ram_1r1w.sv,$(NTT_SV)))
se-sram-sources = $(SE_NTT_CORE) $(SE_NTT_SIM) $(filter-out $(NTT_SIM),$(1))
.PHONY: test-se-ntt
test-se-ntt: se-ntt-views build/se-ntt/ntt.v $(KAT_VEC)
	iverilog -g2012 -s tb_se_ntt_bank -o build/se-ntt/bank.vvp $(SE_NTT_SIM) tb/tb_se_ntt_bank.sv
	vvp build/se-ntt/bank.vvp
	iverilog -g2012 -DQUARC_SE_SKY130 -s tb_ntt -o build/se-ntt/ntt.vvp $(SE_NTT_SIM) build/se-ntt/ntt.v tb/tb_ntt.sv
	vvp build/se-ntt/ntt.vvp

SE_SRAM_SIM := -DQUARC_SE_SKY130 asic/se/sky130_bank.sv $(SE_SRAM_DIR)/model.v
.PHONY: test-se-sram
test-se-sram: SIM_OPT = -O2
test-se-sram: test-rot-sram test-se-ntt $(KAT_VEC) $(SOC_SIM) $(SE_FRAM_SV) build/boot-v2.hex build/boot-v2.hex.pin build/se-fram.mem tb/policy_fram_device.svh | build
	iverilog -g2012 -s tb_se_bank -o build/se-bank.vvp $(SE_SRAM_SIM) tb/tb_se_bank.sv
	vvp build/se-bank.vvp
	iverilog -g2012 -DQUARC_SE_COMPACT -s tb_kue -o build/kue-sram.vvp $(SE_SRAM_SIM) $(SRC_kue)
	vvp build/kue-sram.vvp
	$(call run-sim,bus-sram,tb_bus,$(SE_SRAM_SIM) $(call se-sram-sources,$(SRC_bus)))
	$(call run-sim,kem-private-sram,tb_kem_private,$(SE_SRAM_SIM) $(call se-sram-sources,$(SRC_kem-private)))
	$(call run-sim,se-sram,tb_se_fram,$(SE_SRAM_SIM) -DQUARC_SE_FRAM -DPOLICY_COUNTER $(call se-sram-sources,$(SOC_SIM)) $(SE_FRAM_SV) tb/tb_se_fram.sv)

.PHONY: floorplan-asic-se
floorplan-asic-se: estimate-asic-se-sram
	scripts/se_floorplan.sh
	python3 scripts/se_floorplan_svg.py

# Exploratory OpenROAD run. Each stage also accepts the prior ODB via
# scripts/se_floorplan.sh for incremental engineering runs.
.PHONY: power-asic-se place-asic-se cts-asic-se grt-asic-se
power-asic-se: floorplan-asic-se
	scripts/se_floorplan.sh power
	scripts/se_floorplan.sh audit
place-asic-se: power-asic-se
	scripts/se_floorplan.sh place
	scripts/se_floorplan.sh legalize
cts-asic-se: place-asic-se
	scripts/se_floorplan.sh cts
	scripts/se_floorplan.sh verify
	scripts/se_floorplan.sh hold
	python3 scripts/se_floorplan_svg.py --stage hold
grt-asic-se: cts-asic-se
	scripts/se_floorplan.sh route

.PHONY: grt-asic-se-channels grt-asic-se-drivers grt-asic-se-edges
grt-asic-se-channels grt-asic-se-drivers grt-asic-se-edges: estimate-asic-se-sram
	set -e; for stage in floorplan power audit place legalize cts verify hold route; do \
		SE_LAYOUT=$(@:grt-asic-se-%=%) scripts/se_floorplan.sh "$$stage"; \
	done

# Isolated noise characterization image. No SoC or cryptographic RTL.
ENTROPY_LAB := rtl/noise_source.sv rtl/uart.sv boards/ulx3s_entropy.sv
.PHONY: test-ulx3s-entropy bitstream-ulx3s-entropy
test-ulx3s-entropy: | build
	$(call run-sim,ulx3s-entropy,tb_ulx3s_entropy,$(ENTROPY_LAB) tb/tb_ulx3s_entropy.sv)
	python3 tb/test_entropy_capture.py

build/ulx3s-entropy.json: $(ENTROPY_LAB) | build
	yosys -ql build/ulx3s-entropy-synth.log -p "read_verilog -sv $^; synth_ecp5 -top ulx3s_entropy -json $@.tmp"
	mv $@.tmp $@
build/ulx3s-entropy-seed%.json build/ulx3s-entropy-seed%.config &: build/ulx3s-entropy.json boards/ulx3s.lpf scripts/check_entropy_rings.py
	python3 scripts/check_entropy_rings.py $<
	$(route-ulx-crypto)
bitstream-ulx3s-entropy: build/ulx3s-entropy-seed1.config build/ulx3s-entropy-seed1.json
	ecppack $< build/ulx3s-entropy.bit.tmp
	mv build/ulx3s-entropy.bit.tmp build/ulx3s-entropy.bit
