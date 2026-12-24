IBEX_SV    := $(filter-out ibex/rtl/ibex_tracer.sv ibex/rtl/ibex_tracer_pkg.sv \
                ibex/rtl/ibex_top_tracing.sv, $(wildcard ibex/rtl/*.sv))
IBEX_PRIM  := ibex/vendor/lowrisc_ip/ip/prim
IBEX_PKG   := $(wildcard $(IBEX_PRIM)/rtl/*pkg.sv) $(wildcard $(IBEX_PRIM)_generic/rtl/*pkg.sv)
IBEX_V     := build/ibex.v
QUARC_SRCS := rtl/top.v rtl/bus.v rtl/boot_rom.v rtl/data_ram.v rtl/keccak.v rtl/keccak_engine.v rtl/sha3.v \
               rtl/ntt.v rtl/mlkem.v rtl/shake_sampler.v rtl/sampling.v rtl/mldsa.v rtl/trng.v rtl/drbg.v \
               rtl/kue.v rtl/keystore.v rtl/lifecycle.v rtl/rollback.v \
               rtl/spi_slave.v rtl/uart.v rtl/timer.v
ALL_SRCS   := $(IBEX_V) $(QUARC_SRCS)
# Step 1 bring-up build: hardware ML-KEM/ML-DSA controllers, KUE/keystore/
# lifecycle/rollback/SPI, and (for bring-up) TRNG/DRBG are all omitted.
STEP1_SRCS := $(IBEX_V) rtl/top.v rtl/bus.v rtl/boot_rom.v rtl/data_ram.v \
              rtl/keccak.v rtl/keccak_engine.v rtl/sha3.v rtl/ntt.v \
              rtl/uart.v rtl/timer.v
TB_SRCS    := $(wildcard tb/*.sv)

FW_HEX     := fw/boot.hex

.PHONY: all sim synth synth-step1 pnr bitstream prog formal clean fw \
        test test-host lint check-cape-sync

all: bitstream

build:
	mkdir -p build

$(IBEX_V): $(IBEX_SV)
	mkdir -p build
	# -D SYNTHESIS drops sim-only Ibex code (DPI exports, fcov macros) that
	# Icarus cannot elaborate; the functional core is unaffected.
	sv2v $(IBEX_SV) $(IBEX_PKG) \
		-D SYNTHESIS \
		-I $(IBEX_PRIM)/rtl -I ibex/vendor/lowrisc_ip/dv/sv/dv_utils \
		-y $(IBEX_PRIM)/rtl -y $(IBEX_PRIM)_generic/rtl \
		-w $(IBEX_V)
	# prim_clock_gating is an ICG (latch) cell that Yosys `check -assert`
	# rejects and that we don't need on an FPGA target; make it pass-through.
	sed -i -e '/^module prim_clock_gating (/,/^endmodule$$/{/^[[:space:]]*reg en_latch;$$/d;/^[[:space:]]*always @(\*) begin$$/,/^[[:space:]]*end$$/d;s/^[[:space:]]*assign clk_o = en_latch & clk_i;/assign clk_o = clk_i;/;/^[[:space:]]*initial _sv2v_0 = 0;$$/d;}' $(IBEX_V)

fw: $(FW_HEX)

$(FW_HEX): fw/boot_phase0.S fw/link.ld
	$(MAKE) -C fw

sim: $(IBEX_V) $(FW_HEX)
	iverilog -g2012 -D QUARC_SIM -I rtl -o build/sim.vvp $(ALL_SRCS) $(TB_SRCS) -s tb_top
	vvp build/sim.vvp

sim-%: | build
	iverilog -g2012 -D QUARC_SIM -I rtl -o build/sim_$*.vvp \
		$(if $(filter keccak,$*),,rtl/keccak.v rtl/keccak_engine.v) rtl/$*.v tb/tb_$*.sv -s tb_$*
	vvp build/sim_$*.vvp

# tb_keccak reads reference permutation vectors from kat/
KAT_VEC := kat/keccak_f1600_zero.dat kat/keccak_f1600_count.dat \
           kat/sha3/sha3_256.txt kat/sha3/sha3_512.txt \
           kat/sha3/shake128.txt kat/sha3/shake256.txt kat/drbg.txt \
           kat/ntt_in1.txt kat/ntt_in2.txt kat/ntt_fwd1.txt kat/ntt_fwd2.txt \
           kat/ntt_inv1.txt kat/ntt_mul.txt rtl/ntt_zetas.vh \
           kat/mlkem_pk.txt kat/mlkem_dk.txt kat/mlkem_ct.txt kat/mlkem_ss.txt kat/mlkem_seed.txt \
           kat/mlkem_pk.mem kat/mlkem_dk.mem \
           $(foreach d,12 10 4 1,kat/codec_c_$(d).mem kat/codec_b_$(d).mem) \
           kat/samp_ntt_in.txt kat/samp_ntt_out.txt kat/samp_cbd_in.txt kat/samp_cbd_out.txt

# grouped target (&:, GNU make >= 4.3): one generator run, safe under -j
$(KAT_VEC) &: scripts/gen_kat.py scripts/gen_ntt_kat.py scripts/gen_mlkem_kat.py
	python3 scripts/gen_kat.py
	python3 scripts/gen_ntt_kat.py
	python3 scripts/gen_mlkem_kat.py

sim-keccak: $(KAT_VEC)

# 2-client Keccak engine arbitration
sim-keccak-c2: $(KAT_VEC) | build
	iverilog -g2012 -D QUARC_SIM -o build/sim_keccak_c2.vvp \
		rtl/keccak.v rtl/keccak_engine.v tb/tb_keccak_c2.sv -s tb_keccak_c2
	vvp build/sim_keccak_c2.vvp
sim-mlkem: $(KAT_VEC) | build
	iverilog -g2012 -D QUARC_SIM -o build/sim_mlkem.vvp \
		rtl/keccak.v rtl/keccak_engine.v rtl/sha3.v rtl/shake_sampler.v rtl/sampling.v rtl/ntt.v \
		rtl/mlkem.v tb/tb_mlkem.v -s tb_mlkem -I rtl
	vvp build/sim_mlkem.vvp
sim-mlkem-codec: $(KAT_VEC) | build
	iverilog -g2012 -o build/sim_mlkem_codec.vvp rtl/mlkem_codec.v tb/tb_mlkem_codec.sv -s tb_mlkem_codec
	vvp build/sim_mlkem_codec.vvp
sim-mlkem-util: $(KAT_VEC) | build
	iverilog -g2012 -o build/sim_mlkem_util.vvp rtl/mlkem_codec.v rtl/mlkem_compress.v tb/tb_mlkem_util.sv -s tb_mlkem_util
	vvp build/sim_mlkem_util.vvp
sim-sha3: $(KAT_VEC)
sim-drbg: $(KAT_VEC)
sim-ntt: $(KAT_VEC)
kat-ntt: sim-ntt

# ML-KEM polynomial generation (SHAKE -> SampleNTT/CBD), keccak c1 client
sim-shake-sampler: $(KAT_VEC) | build
	iverilog -g2012 -D QUARC_SIM -I rtl -o build/sim_shake_sampler.vvp \
		rtl/keccak.v rtl/keccak_engine.v rtl/sha3.v rtl/sampling.v rtl/shake_sampler.v \
		tb/tb_shake_sampler.sv -s tb_shake_sampler
	vvp build/sim_shake_sampler.vvp

# ML-KEM sampling datapath (SampleNTT + CBD)
sim-sampling: $(KAT_VEC) | build
	iverilog -g2012 -D QUARC_SIM -o build/sim_sampling.vvp rtl/sampling.v tb/tb_sampling.sv -s tb_sampling
	vvp build/sim_sampling.vvp

# NTT engine client port (driven by the ML-KEM controller)
sim-ntt-c: $(KAT_VEC) | build
	iverilog -g2012 -D QUARC_SIM -I rtl -o build/sim_ntt_c.vvp \
		rtl/keccak.v rtl/keccak_engine.v rtl/ntt.v tb/tb_ntt_c.sv -s tb_ntt_c
	vvp build/sim_ntt_c.vvp
kat-drbg: sim-drbg

# collect a long DRBG bit stream for the SP 800-22 statistical suite
drbg-collect: $(KAT_VEC) | build
	iverilog -g2012 -D QUARC_SIM -I rtl -o build/sim_drbg_collect.vvp \
		rtl/keccak.v rtl/keccak_engine.v rtl/drbg.v tb/tb_drbg_collect.sv -s tb_drbg_collect
	vvp build/sim_drbg_collect.vvp
	@echo "collected -> build/drbg_bits.txt"

# NIST SP 800-22 statistical suite (17 tests) on DRBG output
PY := $(shell python3 -c "import scipy" 2>/dev/null && echo python3 || (test -x "$(HOME)/.pyenv/shims/python3" && echo "$(HOME)/.pyenv/shims/python3" || echo python3))
sp80022: drbg-collect
	$(PY) scripts/run_sp80022.py

# SoC-level SHA-3 test: boots the boot_sha3 firmware on quarc_top and checks
# the UART for "SHA3 OK".
FW_SHA3_HEX := fw/boot_sha3.hex
FW_ENTROPY_HEX := fw/boot_entropy.hex
FW_NTT_HEX := fw/boot_ntt.hex
FW_MLKEM_HEX := fw/boot_mlkem.hex

$(FW_SHA3_HEX): fw/boot_sha3.S fw/link.ld
	$(MAKE) -C fw

$(FW_ENTROPY_HEX): fw/boot_entropy.S fw/link.ld
	$(MAKE) -C fw

$(FW_NTT_HEX): fw/boot_ntt.S fw/link.ld
	$(MAKE) -C fw

$(FW_MLKEM_HEX): fw/boot_mlkem.S fw/link.ld
	$(MAKE) -C fw

fw/boot_ram.hex: fw/boot_ram.S fw/link.ld
	$(MAKE) -C fw

sim-sha3-soc: $(IBEX_V) $(FW_SHA3_HEX)
	iverilog -g2012 -D QUARC_SIM -I rtl -o build/sim_sha3_soc.vvp $(IBEX_V) $(QUARC_SRCS) tb/tb_sha3_soc.sv -s tb_sha3_soc
	vvp build/sim_sha3_soc.vvp

sim-entropy-soc: $(IBEX_V) $(FW_ENTROPY_HEX)
	iverilog -g2012 -D QUARC_SIM -I rtl -o build/sim_entropy_soc.vvp $(IBEX_V) $(QUARC_SRCS) tb/tb_entropy_soc.sv -s tb_entropy_soc
	vvp build/sim_entropy_soc.vvp

sim-ntt-soc: $(IBEX_V) $(FW_NTT_HEX)
	iverilog -g2012 -D QUARC_SIM -I rtl -o build/sim_ntt_soc.vvp $(IBEX_V) $(QUARC_SRCS) tb/tb_ntt_soc.sv -s tb_ntt_soc
	vvp build/sim_ntt_soc.vvp

sim-ram-soc: $(IBEX_V) fw/boot_ram.hex
	iverilog -g2012 -D QUARC_SIM -I rtl -o build/sim_ram_soc.vvp $(IBEX_V) $(QUARC_SRCS) tb/tb_ram_soc.sv -s tb_ram_soc
	vvp build/sim_ram_soc.vvp

sim-mlkem-soc: $(IBEX_V) $(FW_MLKEM_HEX)
	iverilog -g2012 -D QUARC_SIM -I rtl -o build/sim_mlkem_soc.vvp $(IBEX_V) $(QUARC_SRCS) tb/tb_mlkem_soc.sv -s tb_mlkem_soc
	vvp build/sim_mlkem_soc.vvp

sim-mlkem-sw-soc: $(IBEX_V) fw/boot_mlkem_sw.hex
	iverilog -g2012 -D QUARC_SIM -I rtl -o build/sim_mlkem_sw_soc.vvp $(IBEX_V) $(QUARC_SRCS) tb/tb_mlkem_sw_soc.sv -s tb_mlkem_sw_soc
	vvp build/sim_mlkem_sw_soc.vvp

synth: $(IBEX_V)
	yosys -p "read_verilog -I rtl $(ALL_SRCS); synth_ecp5 -abc9 -top quarc_top -json build/quarc.json" 2>&1 | tee build/synth.log
	@grep -E "Number of cells|LUT4|TRELLIS_FF|EBR" build/synth.log

synth-step1: $(IBEX_V)
	yosys -p "read_verilog -I rtl $(STEP1_SRCS); synth_ecp5 -abc9 -top quarc_top -json build/quarc_step1.json" 2>&1 | tee build/synth_step1.log
	@grep -E "Number of cells|LUT4|TRELLIS_FF|EBR" build/synth_step1.log

pnr: synth
	nextpnr-ecp5 --85k --package CABGA381 --json build/quarc.json \
	             --lpf boards/ulx3s.lpf --textcfg build/quarc.config \
	             --freq 50 --timing-allow-fail 2>&1 | tee build/pnr.log
	@grep -E "Max frequency|critical path" build/pnr.log

bitstream: pnr
	ecppack --svf build/quarc.svf build/quarc.config build/quarc.bit

prog: build/quarc.bit
	openFPGALoader -b ulx3s build/quarc.bit

# bus_decoder, pmp_config, kue_policy and lifecycle_fsm proofs are planned for
# Phase 6; add them here once they exist.
formal:
	sby -f formal/keccak.sby
	sby -f formal/trng_health.sby

formal-%:
	sby -f formal/$*.sby

kat: $(KAT_VEC)
	python3 scripts/run_kat.py

# ---------------------------------------------------------------------------
# Regression: everything that needs only iverilog, python3 and a C compiler
# (no Ibex submodule, sv2v or RISC-V toolchain). Testbenches always exit 0, so
# scripts/check_sim.sh decides pass/fail from their output.
# ---------------------------------------------------------------------------
UNIT_TESTS := keccak keccak-c2 sha3 drbg trng ntt ntt-c sampling shake-sampler \
              mlkem-codec mlkem-util mlkem
CAPE_GW    := boards/beaglev-fire/gateware
CAPE_HDL   := $(CAPE_GW)/sources/FPGA-design/script_support/components/CAPE/QUARC/HDL

test: check-cape-sync test-host $(addprefix test-,$(UNIT_TESTS)) test-cape kat
	@echo "ALL TESTS PASSED"

$(addprefix test-,$(UNIT_TESTS)): test-%: $(KAT_VEC)
	@scripts/check_sim.sh $* $(MAKE) --no-print-directory sim-$*

test-cape: $(KAT_VEC) | build
	@scripts/check_sim.sh cape $(MAKE) --no-print-directory sim-cape

sim-cape: | build
	iverilog -g2012 -I $(CAPE_HDL) -o build/sim_cape.vvp $(CAPE_HDL)/apb_quarc.v \
		$(CAPE_HDL)/sha3.v $(CAPE_HDL)/keccak.v $(CAPE_HDL)/keccak_engine.v \
		$(CAPE_HDL)/ntt.v $(CAPE_GW)/tb_apb_quarc.sv
	vvp build/sim_cape.vvp

test-host:
	$(MAKE) -C tools/host_test run

# The cape carries copies of the shared RTL; they must not drift.
check-cape-sync:
	@for f in keccak.v keccak_engine.v sha3.v ntt.v ntt_zetas.vh; do \
		cmp rtl/$$f $(CAPE_HDL)/$$f || exit 1; done
	@echo "cape RTL in sync"

# Existing width/unused/style warnings are waived for now; everything else
# (latches, multiple drivers, missing pins, ...) is an error.
LINT_WAIVE := -Wno-DECLFILENAME -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
              -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-CASEINCOMPLETE -Wno-SYNCASYNCNET
LINT_TOPS  := quarc_bus mlkem drbg trng mlkem_codec mlkem_compress mldsa kue keystore \
              lifecycle rollback spi_slave
lint:
	@for t in $(LINT_TOPS); do echo "lint $$t"; \
		verilator --lint-only -Wall $(LINT_WAIVE) -Irtl scripts/lint.vlt \
			$(filter-out rtl/top.v,$(wildcard rtl/*.v)) --top-module $$t || exit 1; done

clean:
	rm -rf build/
	$(MAKE) -C fw clean
