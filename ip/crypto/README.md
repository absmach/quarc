# Ibex APB reference for Quarc SE development

Evaluation draft 0.1.0-draft.1 includes the SystemVerilog APB4 service,
private Ibex integration, measured service ROM sources, locked PMP setup,
ML-KEM-768 engine, watchdog, volatile slots, simulation benches and proofs.
This configuration uses Quarc's fixed-ROM boot path. The signing-anchor
RoT package is separate. The complete production Crypto profile remains
under development.

## Getting started

Verify the archive against a digest received through a trusted channel.
Inside the extracted directory run the following with GNU Make 4.3 or
later, Python 3, Verilator, Icarus, C99 and C++ compilers and coreutils.

```sh
sha256sum -c SHA256SUMS
make -j1 check-crypto
```

This tests the [optional private generator](docs/crypto-random.md) and mailbox, runs the [C driver](docs/crypto-mailbox.md#portable-c-driver) against RTL and builds test vectors offline. The full SoC
requires sv2v, Verilator and a separate checkout of lowRISC Ibex with
its vendored primitives. Set IBEX_DIR to the clean checkout matching
IBEX_REVISION. The default directory is ibex. For the ROM use a RISC-V
multilib compiler supporting RV32IMC and Zicsr.

```sh
export IBEX_DIR=/path/to/ibex
make -j1 lint-crypto
make -j1 check-pmp-boot CROSS=riscv64-unknown-elf-
make -j1 test-crypto-driver-soc CROSS=riscv64-unknown-elf-
make -j1 test-crypto-soc CROSS=riscv64-unknown-elf-
make -j1 prove-crypto
make -j1 crypto-soc-ecp5 CROSS=riscv64-unknown-elf- CRYPTO_SEEDS="1 2"
```

The formal and FPGA targets use the OSS CAD Suite with Slang, SymbiYosys,
Yices and nextpnr-ecp5. The optional `make -j1 test-kem-acvp` downloads
pinned public NIST samples into build/acvp. All other targets use local
inputs. The archive excludes third-party processor sources, generated
firmware, external samples, private credentials and FPGA build products.

## Integration boundary

Read docs/crypto-mailbox.md and docs/key-slots.md first. Use the testbench
in tb/tb_crypto_soc.sv as the APB transaction example. Compile the generated
build/ibex.v alongside rtl/crypto/quarc_crypto_v1.f from the package root.
The file list selects QUARC_CRYPTO. Define QUARC_SIM for simulation only.
The synthesis target uses an ECP5-specific entropy source. Supply an
appropriate technology implementation when porting to another process.

The platform must provide authenticated and exclusive owner grants, trusted
lifecycle controls, synchronous APB, a 25 MHz clock and timeout handling.
Changing the grant resets the private service and destroys volatile keys.
The internal session result has no external consumer in this evaluation
configuration. Persistent key protection, production entropy, side-channel
and fault qualification, authenticated updates and board timing remain open.
Check manifest.json for the base revision and modification status.
