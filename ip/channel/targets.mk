# SPDX-License-Identifier: Apache-2.0
# The full service uses a shared verifier and lane-serial SHAKE.
CHANNEL_FILELIST := rtl/crypto/quarc_channel_service.f
CHANNEL_INPUTS := $(shell cat $(CHANNEL_FILELIST))
CHANNEL_FLAGS := $(patsubst +define+%,-D%,$(filter +define+%,$(CHANNEL_INPUTS)))
CHANNEL_SERVICE := $(filter-out +% $(NTT_SV) rtl/kem_ntt.sv $(KMASK_SV),$(CHANNEL_INPUTS))
SRC_channel := $(NTT_SIM) $(KEM_NTT_SIM) $(KMASK_SIM) $(CHANNEL_SERVICE) tb/tb_channel.sv
sim-channel: SIM_OPT = -O2
sim-channel: private UNIT_FLAGS = $(CHANNEL_FLAGS)
test-channel sim-channel: tb/vectors/channel.mem rtl/crypto/mldsa_zetas.mem
CHANNEL_SIM = $(if $(filter verilator,$(SIM)),build/vl/channel/Vtb_channel,vvp build/sim_channel.vvp)
.PHONY: check-channel-peer
check-channel-peer: test-channel
	python3 scripts/channel_peer.py --response build/channel.bin --reply build/channel-reply.hex
	$(CHANNEL_SIM) +bad
	$(CHANNEL_SIM) +cancel
	$(CHANNEL_SIM) +interrupt
	$(CHANNEL_SIM) +revoke
	$(CHANNEL_SIM) +stall
	$(CHANNEL_SIM) +deadline
	$(CHANNEL_SIM) +withdraw
	python3 scripts/channel_peer.py --response build/channel-bad.bin
build/channel-service.json: $(NTT_V) $(KEM_NTT_V) $(KMASK_V) $(CHANNEL_SERVICE) $(CHANNEL_FILELIST) rtl/crypto/mldsa_zetas.mem | build
	yosys -ql build/channel-service-synth.log -p "read_verilog -I rtl $(NTT_V) $(KEM_NTT_V) $(KMASK_V); read_verilog -sv -I rtl $(CHANNEL_FLAGS) $(CHANNEL_SERVICE); synth_ecp5 -top quarc_channel_service -json $@.tmp; check -assert"
	mv $@.tmp $@
CHANNEL_PNR := --85k --package CABGA381 --speed 6 --out-of-context --threads 2 --router router2 --router2-alt-weights --freq 25 --seed 1
.PHONY: place-channel-service path-channel-service
place-channel-service: build/channel-service-placed.json
	grep -E 'TRELLIS_COMB:|TRELLIS_FF:|DP16KD:|MULT18X18D:|Estimated post-place' build/channel-service-placement.log
path-channel-service: build/channel-service-placed.sdf build/channel-service-placement.log
	python3 scripts/placement_path.py $^ --budget-ps 40000
build/channel-service-placed.json build/channel-service-placed.sdf build/channel-service-placement.log &: build/channel-service.json
	nextpnr-ecp5 $(CHANNEL_PNR) --parallel-refine --placer-heap-beta 0.55 --placer-heap-cell-placement-timeout 65536 \
		--no-route --json $< --write build/channel-service-placed.json.tmp --sdf build/channel-service-placed.sdf.tmp \
		>build/channel-service-placement.log.tmp 2>&1 || { tail -20 build/channel-service-placement.log.tmp; exit 1; }
	mv build/channel-service-placement.log.tmp build/channel-service-placement.log
	mv build/channel-service-placed.sdf.tmp build/channel-service-placed.sdf
	mv build/channel-service-placed.json.tmp build/channel-service-placed.json
build/channel-service-route.json: build/channel-service-placed.json
	nextpnr-ecp5 $(CHANNEL_PNR) --no-pack --no-place --json $< --report $@.tmp \
		--router2-heatmap build/channel-service-map >build/channel-service-route.log 2>&1 || { tail -20 build/channel-service-route.log; exit 1; }
	mv $@.tmp $@
.PHONY: area-channel-service
area-channel-service: build/channel-service.json
	nextpnr-ecp5 --85k --package CABGA381 --speed 6 --out-of-context --threads 1 --pack-only --json $< >build/channel-service-area.log 2>&1 || { tail -20 build/channel-service-area.log; exit 1; }
	grep -E 'TRELLIS_COMB:|TRELLIS_FF:|MULT18X18D:|DP16KD:' build/channel-service-area.log

.PHONY: timing-channel-service lint-channel-service prove-channel-service
timing-channel-service: build/channel-service-route.json
	python3 scripts/rot_ecp5.py --clock clk $<

lint-channel-service:
	verilator --lint-only -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD \
		--top-module quarc_channel_service -f $(CHANNEL_FILELIST)

prove-channel-service: formal-channel_sign formal-channel_kem formal-channel formal-handshake formal-x25519 formal-session formal-session_packets formal-gcm formal-gcm_packets

# Public-port host exchange. Use the service's full negotiation budget
# because the number of signing attempts varies with the fresh transcript.
CHANNEL_HOST_SIM := build/vl/channel-host/Vtb_channel
$(CHANNEL_HOST_SIM): $(filter rtl/%,$(CHANNEL_INPUTS)) $(CHANNEL_FILELIST) tb/tb_channel.sv rtl/ntt_zetas.vh rtl/crypto/mldsa_zetas.mem
	mkdir -p $(@D)
	verilator --binary --timing --assert -j 1 -Wno-fatal -Wno-lint -Wno-style -CFLAGS -O2 \
		-DQUARC_SIM --top-module tb_channel -GNegotiationBits=26 -Mdir $(@D) -f $(CHANNEL_FILELIST) tb/tb_channel.sv

.PHONY: check-channel-host test-channel-host
test-channel-host:
	PYTHONPATH=drivers/crypto python3 tb/test_channel_host.py

check-channel-host: test-channel-host $(CHANNEL_HOST_SIM)
	PYTHONPATH=drivers/crypto python3 tb/channel_host.py $(CHANNEL_HOST_SIM)
