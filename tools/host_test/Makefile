# Host-side ML-KEM KAT self-test harness.
#
# Builds fw/mlkem_sw.c (the exact SoC firmware) against software models of the
# sha3 / ntt coprocessors so the full ML-KEM-768 KAT self-test can run on any
# host CPU - including the BeagleV-Fire's hard RISC-V cores. See
# docs/guides/beaglev-fire-bringup.md for the board bring-up instructions.

CC      ?= cc
CFLAGS  ?= -O2 -Wall -Wextra
CPPFLAGS = -DHOST_TEST -I../../fw

HOST_SRCS = host_emu.c ../../fw/mlkem_sw.c

mlkem_kek: $(HOST_SRCS) ../../fw/masked.h
	$(CC) $(CPPFLAGS) $(CFLAGS) -o $@ $(HOST_SRCS)

# The gadget test takes compress_range() straight from the firmware source
compress_range.inc: ../../fw/mlkem_sw.c
	sed -n '/^static void compress_range/,/^}/p' $< > $@

test_masked: test_masked.c compress_range.inc ../../fw/masked.h
	$(CC) $(CFLAGS) -o $@ test_masked.c

run: mlkem_kek test_masked
	./test_masked
	./mlkem_kek

clean:
	rm -f mlkem_kek test_masked compress_range.inc

.PHONY: run clean
