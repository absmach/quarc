# fw/Makefile - firmware builds
#
# Outputs 32-bit-word memh files (one word per line) consumed by
# rtl/boot_rom.sv via $readmemh:
#   boot.hex          default firmware (boot_phase0.S, banner)
#   boot_sha3.hex     Phase 1 SHA-3 self-test (boot_sha3.S)
#   boot_mlkem.hex    private engine loopback (public data only)
#   boot_mlkem_sw.hex software ML-KEM-768 (crt0.S + mlkem_sw.c)

CROSS    ?= riscv32-unknown-elf-
CC       := $(CROSS)gcc
OBJCOPY  := $(CROSS)objcopy
OBJDUMP  := $(CROSS)objdump

CFLAGS   := -march=rv32imc -mabi=ilp32 -nostdlib -nostartfiles -Os \
            -ffunction-sections -fdata-sections -fno-builtin
LDFLAGS  := -T link.ld -Wl,--gc-sections

# Pin the bytes from the linked binary, never a post-build edit of the hex.
PACK_BOOT := ../scripts/pack_boot.py
BIN2HEX = python3 $(PACK_BOOT) --version $$(cat boot.version)

.PHONY: all clean
all: boot.hex boot_sha3.hex boot_entropy.hex boot_ntt.hex boot_ram.hex boot_pmp.hex boot_leak.hex boot_mlkem.hex boot_mlkem_sw.hex

build/boot_%.elf: boot_%.S pmp.h link.ld
	mkdir -p build
	$(CC) $(CFLAGS) $(LDFLAGS) $< -o $@
	$(OBJDUMP) -d $@ > build/boot_$*.lst

# C firmware: crt0.S + C sources
build/boot_leak.elf: crt0.S pmp.h boot_leak.c mlkem_sw.c masked.h mlkem_kat.h link.ld
	mkdir -p build
	$(CC) $(CFLAGS) -Wno-unused-function $(LDFLAGS) crt0.S boot_leak.c -o $@
	$(OBJDUMP) -d $@ > build/boot_leak.lst

build/boot_mlkem_sw.elf: crt0.S pmp.h mlkem_sw.c masked.h mlkem_kat.h link.ld
	mkdir -p build
	$(CC) $(CFLAGS) $(LDFLAGS) crt0.S mlkem_sw.c -o $@
	$(OBJDUMP) -d $@ > build/boot_mlkem_sw.lst

build/boot_%.bin: build/boot_%.elf
	$(OBJCOPY) -O binary $< $@

boot.hex boot.hex.pin &: build/boot_phase0.bin $(PACK_BOOT) boot.version
	$(BIN2HEX) $< $(patsubst %.pin,%,$@)

boot_%.hex boot_%.hex.pin &: build/boot_%.bin $(PACK_BOOT) boot.version
	$(BIN2HEX) $< $(patsubst %.pin,%,$@)

clean:
	rm -rf build boot.hex boot_*.hex boot.hex.pin boot_*.hex.pin
