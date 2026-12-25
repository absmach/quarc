# Fixed ROM verification

The FPGA configuration is trusted. The configuration contains the 32 KiB
ROM, a separate digest and version, and a minimum version. The CPU has no
write path to these values. Replacing the bitstream can replace all of them.
This design detects a mismatch between the installed ROM and its pin.
Authenticating a field update requires a trusted public key, a signature
verifier and protected persistent storage.

## From reset to confirmation

1. The [policy store](policy-store.md) recovers the lifecycle and floor.
   Invalid storage halts boot before any ROM request. On successful recovery
   `rtl/boot_guard.sv` takes ownership of the data port. Ibex stays
   in reset with its instruction request disabled. The controller reads the
   actual instruction ROM through its read-only data port.
2. The controller streams the little-endian 32-bit version and all 8,192
   little-endian words, including padding, into the existing SHA3-256
   accelerator. It compares all eight digest words. The public mask seed is
   used for this public measurement only.
3. `rtl/rollback.sv` requires a matching nonzero pin and a version at least
   as high as its floor. A bus error, an unsolicited response, a timeout
   (2²⁰ clocks), a bad digest or an old version keeps Ibex stopped. LED 2
   indicates a boot failure. On success the controller resets the bus and
   sponge before handing them to Ibex, clearing the measurement seed.
4. The verified ROM sets and reads back the PMP configuration, then writes
   a one-shot confirmation and checks the result. Hardware commits only the
   version used for measurement. The data bus waits for the store to verify
   publication before firmware can read confirmation. A reset before the
   selector changes retains the old floor. A reset after the switch retains
   the new floor even if firmware missed the acknowledgement.
   Confirmation records successful ROM startup through PMP setup.
   It does not attest to application health.

## Boot registers

The bus accepts aligned word accesses on the crypto page. Other offsets
raise access faults. Firmware can read the following registers.

| Address | Read | Write |
| --- | --- | --- |
| `0x1000_0700` | Minimum accepted version | Fault |
| `0x1000_0704` | Version measured for this boot | Fault |
| `0x1000_0708` | Bit 0 indicates confirmation | One full-word write of `0x51415243` during trial |

The floor starts at the top-level `MIN_VERSION` parameter (default 1)
and survives a warm reset. Reconfiguration or power loss restores the
configured minimum. There is no field update path or OTP counter yet.

## Build and verification

Set `fw/boot.version` to a nonzero 32-bit integer. The firmware build runs
`scripts/pack_boot.py` on each linked binary. It rejects empty or oversized
inputs and writes two files together. For the banner image these are
`fw/boot.hex` and `fw/boot.hex.pin`. The latter contains the version followed
by eight digest words. Its bytes correspond to
`SHA3-256(LE32(version) || zero_padded_ROM)`. Rebuilding from untrusted
source would generate a matching pin for that source. Review and protect
the build inputs and configuration distribution accordingly.

`make test-pack-boot` checks the image size and version bounds, partial
words and byte order against a fixed OpenSSL digest.

Run `make test-boot-soc test-boot-fail-soc test-pmp-soc CROSS=riscv64-unknown-elf-`.
The negative bench changes the reset vector, the final padding word and
the version independently. It also checks a matching ROM below the configured
minimum. All four cases require a halt with no instruction fetch.
`make formal-boot_guard formal-rollback formal-bus_decoder` checks control
flow, transaction counts, floor monotonicity and the confirmation decoder.
The guard proof abstracts data returned from ROM and SHA-3. The simulation
exercises the actual accelerator and boot image.
