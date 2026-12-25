# Quarc

Quarc is an open-source FPGA prototype of a post-quantum secure element
for IoT. An Ibex RISC-V core boots from ROM and locks memory protection.
The current ML-KEM-768 firmware uses SHA-3 and NTT accelerators and handles
secret shares in CPU-accessible memory. Hardware key isolation and verified
boot remain design goals. See the [security comparison](docs/security-comparison.md)
and [IP block plan](docs/ip-block-plan.md).

## Target features

- ML-KEM-768 and ML-DSA-65 per FIPS 203/204
- Key usage enforced in RTL, not firmware convention
- Secure boot with anti-rollback
- Noise IK host channel (ML-KEM + X25519 hybrid, AES-256-GCM)
- TRNG with SP 800-90B health tests, SHAKE-256 DRBG

## Status

| Phase | Deliverable                               | Status                                    |
| :---: | ----------------------------------------- | ----------------------------------------- |
|  0–1  | Foundation, Keccak/SHA-3                  | verified                                  |
|   2   | Entropy (TRNG, DRBG)                      | sim-verified; TRNG source is a placeholder |
|   3   | NTT engine                                | sim-verified; basemul timing closure open |
|   4   | ML-KEM-768                                | software path passes the full KAT         |
|  5–8  | ML-DSA, security policy, SPI, integration | not started                               |

SHA-3 and the NTT butterflies are verified on silicon (BeagleV-Fire); the full
ML-KEM-768 KAT on the board is blocked by basemul timing closure. Details in the
[status dashboard](docs/README.md).

## Quick start

```bash
git clone <repo-url> quarc && cd quarc
git submodule update --init --recursive

# host self-test, no hardware needed
cd tools/host_test && make run    # expect: HOST KAT: PASS

# unit tests and lint: verilator, python3, C++ compiler
make -j4 test
make lint

# same tests on Icarus; needs iverilog and sv2v
scripts/get_sv2v.sh ~/.local/bin
make -j4 test SIM=icarus

# firmware on the simulated SoC; needs sv2v and a RISC-V GCC
make test-soc CROSS=riscv64-unknown-elf-

# formal proofs (sby, yices), full SoC simulation, synthesis (yosys)
make formal
make sim      # full SoC simulation
make synth    # synthesis + LUT report
```

To bring up real hardware, follow [Guide 1](docs/guides/beaglev-fire-bringup.md).

## Documentation

All documentation is under [`docs/`](docs/README.md):

- [Product requirements](docs/prd.md)
- [Implementation plan](docs/implementation-plan.md)
- [Architecture reference](docs/architecture.md)
- [Guide 1: board bring-up](docs/guides/beaglev-fire-bringup.md)
- [Guide 2: gateware build, flash, verify](docs/guides/gateware-build-flash.md)

## License

Open source under two licenses:

- **Apache-2.0** (`LICENSE`) — firmware, tools, scripts, testbenches, documentation
- **CERN Open Hardware Licence v2 - Permissive** (`LICENSE-HARDWARE`) — all RTL and gateware (`rtl/`, `boards/*/gateware`)

Both are permissive; the synthesis path uses only MIT/ISC/BSD/Apache-2.0
components (no GPL/LGPL).
