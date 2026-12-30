# SPDX-License-Identifier: Apache-2.0
# Run from the repository root with make -f asic/crypto/service.mk service.
include ip/common/soc.mk
include ip/crypto/targets.mk

work := build/asic-crypto/service
lib := build/asic-rot-counter/corners/sky130_fd_sc_hd__tt_025C_1v80.lib
large := sky130_sram_2kbyte_1rw1r_32x512_8
small := sky130_sram_1kbyte_1rw1r_32x256_8
macros := asic/se/sky130_ntt.sv asic/se/sky130_bank.sv asic/se/sky130_kem.sv
.PHONY: service
service: $(ALL_SRCS) $(CRYPTO_SV) fw/boot_crypto.hex fw/boot_crypto.hex.pin
	mkdir -p $(work)
	grep 'tt_025C_1v80.lib' asic/rot/corners.sha256 | (cd build/asic-rot-counter/corners && sha256sum -c -)
	cd build/asic-rot-sram32/views && sha256sum -c ../../../asic/rot/sram.sha256
	cd build/se-ntt && sha256sum -c ../../asic/se/ntt.sha256
	yosys -ql $(work)/map.log -p "read_liberty -lib build/asic-rot-sram32/views/$(large)_TT_1p8V_25C.lib; \
		read_liberty -lib build/se-ntt/$(small)_TT_1p8V_25C.lib; \
		read_verilog -I rtl $(filter %.v,$(ALL_SRCS)); \
		read_verilog -sv -DQUARC_CRYPTO -DQUARC_SE_SKY130 -I rtl -overwrite $(macros) $(filter-out rtl/noise_source.sv,$(SYS_SV)) $(CRYPTO_SV) asic/se/noise_stub.sv; \
		synth -flatten -top quarc_top -run :fine; memory_map; opt -full; \
		select -assert-count 37 t:$(large); select -assert-count 8 t:$(small); \
		techmap; opt -fast; dfflibmap -liberty $(lib); \
		abc -dont_use sky130_fd_sc_hd__probe* -dont_use sky130_fd_sc_hd__lpflow* -script asic/se/area.abc -liberty $(lib); \
		clean; stat -top quarc_top -liberty $(lib); expose -evert t:noise_source; select -assert-none t:noise_source; \
		write_verilog -noattr -noexpr -nohex $(work)/digital.v"
