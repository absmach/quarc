# Quarc

Quarc is the open-source security IP family of Abstract Machines. Its
[product strategy](docs/ip-family.md) defines three cumulative configurations.

| Profile | Scope | First use |
| --- | --- | --- |
| [Quarc RoT](docs/rot.md) | Boot authorization, lifecycle, rollback and protection interfaces | [Standalone policy fixture](docs/rot-handoff.md) |
| [Quarc Crypto](docs/ip-family.md#quarc-crypto--cryptographic-subsystem) | RoT plus cryptographic acceleration, private key slots and entropy | [ML-KEM component program](docs/ip-block-plan.md) |
| [Quarc SE](docs/roadmap.md) | Crypto plus isolated compute, memory, identity and secure host services | Standalone secure element FPGA prototype |

The [technical decisions](docs/ip-decisions.md) distinguish the target
architecture from delivered components and open integration questions.
The [RoT design record](docs/rot-design-record.md) explains the integration boundary.
The [SKY130 HD implementation](docs/rot-asic.md) of the policy core meets
25 MHz across [five cell timing corners](docs/rot-corners.md).

## Embedded RoT source package

Run `make -j1 test-rot-package` to build the draft source archive in
`build/dist/` and test a fresh extraction. The [packaging guide](docs/rot-package.md)
describes the included profiles, verification commands and release limits.

## Standalone secure element today

Hardware [checks the fixed ROM and version](docs/boot.md)
before releasing Ibex, which locks memory protection.
The [private ML-KEM-768 engine](docs/key-slots.md) generates
keys in volatile slots and performs encapsulation and decapsulation in
SystemVerilog. Ibex exchanges public keys, ciphertexts and status. Session
shares stay in hardware. The [lifecycle controller](docs/key-slots.md#lifecycle)
restricts the board to Manufacturing until a trusted provisioner is available.
The simulation supplies private provisioning signals to exercise the other states. The separate C reference still uses CPU memory.
Signed updates, persistent anti-rollback and the secure channel remain design goals. See the
[security comparison](docs/security-comparison.md) and
[IP block plan](docs/ip-block-plan.md).

## Standalone SE target features

- ML-KEM-768 and ML-DSA-65 per FIPS 203/204
- Key usage enforced in RTL, not firmware convention
- Secure boot with anti-rollback
- Noise IK host channel (ML-KEM + X25519 hybrid, AES-256-GCM)
- TRNG with SP 800-90B health tests, SHAKE-256 DRBG

## Standalone SE status

See the [secure element roadmap](docs/roadmap.md) for current priorities.

| Phase | Deliverable                               | Status                                    |
| :---: | ----------------------------------------- | ----------------------------------------- |
|  0–1  | Foundation, Keccak/SHA-3                  | verified                                  |
|   2   | Entropy (TRNG, DRBG)                      | ring source needs entropy measurements   |
|   3   | NTT engine                                | sim-verified; basemul timing closure open |
|   4   | ML-KEM-768                                | private engine and C reference tested     |
|  5–8  | ML-DSA, security policy, SPI, integration | PMP and slot policy implemented           |

SHA-3 and the NTT butterflies are verified on silicon (BeagleV-Fire); the full
ML-KEM-768 KAT on the board is blocked by basemul timing closure. Details in the
[status dashboard](docs/README.md).

## Quick start

```bash
git clone <repo-url> quarc && cd quarc
git submodule update --init --recursive

# host self-test, no hardware needed
make -C tools/host_test run    # expect: HOST KAT: PASS

# unit tests and lint: verilator, python3, C++ compiler
make -j4 test
make lint

# same tests on Icarus; needs iverilog and sv2v
scripts/get_sv2v.sh ~/.local/bin
make -j4 test SIM=icarus

# firmware on the simulated SoC; needs sv2v and a RISC-V GCC
make test-kem-private
make test-policy-soc CROSS=riscv64-unknown-elf-
make test-boot-fail-soc CROSS=riscv64-unknown-elf-
make test-mlkem-soc CROSS=riscv64-unknown-elf-
make test-crypto-soc CROSS=riscv64-unknown-elf-
make test-soc CROSS=riscv64-unknown-elf-

# formal proofs (sby, yices, sv2v, pinned Ibex), SoC simulation and synthesis
make formal
make sim      # full SoC simulation
make synth    # synthesis + LUT report
make bitstream CROSS=riscv64-unknown-elf-  # ULX3S ECP5-85K, no programming
make test-ulx3s-crypto CROSS=riscv64-unknown-elf-  # board loopback in simulation
```

The ULX3S build uses the default boot ROM and the 25 MHz board oscillator.
It requires nextpnr-ecp5 and ecppack in addition to the synthesis tools.
Check the final routed frequency in `build/pnr.json` or `build/pnr.log`.
The earlier placement estimate can differ substantially. A successful build
produces `build/quarc.bit` and `build/quarc.svf`.

To bring up real hardware, follow [Guide 1](docs/guides/beaglev-fire-bringup.md).

## Documentation

All documentation is under [`docs/`](docs/README.md):

- [Quarc RoT integration contract](docs/rot.md)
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
