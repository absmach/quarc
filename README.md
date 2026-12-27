<div align="center">

<h1><img src="docs/assets/quarc.svg" width="344" alt="Quarc"></h1>

**Open hardware for secure boot and post-quantum key exchange**

A family of SystemVerilog security cores by [Abstract Machines](https://absmach.eu/)

[![CI](https://github.com/absmach/quarc/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/absmach/quarc/actions/workflows/ci.yml)
[![RTL license](https://img.shields.io/badge/RTL-CERN--OHL--P--2.0-087f85)](LICENSE-HARDWARE)
[![Software license](https://img.shields.io/badge/Software-Apache--2.0-2563eb)](LICENSE)

[Quick start](#quick-start) · [IP family](#ip-family) · [Physical design](#physical-design) · [Documentation](docs/README.md) · [Roadmap](docs/roadmap.md)

</div>

Quarc gives chip designers hardware control over **which firmware can run** and **how private keys can be used**. Integrate the root of trust with an existing processor, add a cryptographic subsystem, or explore the standalone secure element built around Ibex.

## Physical design

Two Quarc root-of-trust configurations meet **25 MHz across five SKY130 HD cell timing corners**. The managed version adds factory initialization and runtime access to protected storage through a shared 32-bit port.

| [RoT policy core](docs/rot-corners.md) | [Managed RoT](docs/rot-managed-asic.md) |
| :---: | :---: |
| [![OpenROAD routing for the Quarc policy core](docs/assets/quarc_rot_v1.png)](docs/assets/quarc_rot_v1.png) | [![OpenROAD routing for the managed Quarc root of trust](docs/assets/quarc_rot_managed.png)](docs/assets/quarc_rot_managed.png) |
| 331.645 × 331.645 µm | 413.055 × 413.055 µm |

KLayout rendered these views from the final OpenROAD GDSII files. Each block fills its frame at a different scale. Select either image to inspect the wiring at full resolution.

| Post-route result | Policy core | Managed RoT |
| --- | ---: | ---: |
| Block footprint | 0.110 mm² | 0.171 mm² |
| Mapped flip-flops | 520 | 882 |
| Worst setup slack at 25 MHz | +11.238 ns | +10.881 ns |
| Worst hold slack at 25 MHz | +0.101 ns | +0.064 ns |
| Routing / antenna violations | 0 / 0 | 0 / 0 |
| KLayout design-rule violations | 0 | 0 |
| Layout vs. schematic | Match | Match |
| Logic equivalence | Pass | Pass |

These are **pre-silicon block results**. The table uses OpenROAD finish margins. Each layout also passed independent timing checks with five cell libraries and one extracted wiring model. The layouts exclude the memory macro, signature verifier and processor. Full-chip integration and foundry signoff remain open.

<details>
<summary><strong>Reproduce the layouts, checks and images</strong></summary>

Follow the [tool prerequisites](docs/rot-corners.md#reproduction). Run from the repository root with Docker available. The builds use one CPU each and can take several hours.

```sh
make -j1 check-asic-rot-mc
make -j1 check-asic-rot-managed
scripts/asic_rot.sh render
```

The [renderer](scripts/render_rot.py) reads both final GDSII files and writes the PNGs in [docs/assets](docs/assets). Blue shows local interconnect and the first two metal layers, turquoise shows metal 3, and gold and copper show metals 4 and 5.

</details>

## IP family

| Configuration | What it provides | Start here |
| --- | --- | --- |
| **Quarc RoT** | CPU-independent boot authorization, lifecycle control and rollback protection. The host supplies trusted verification and protected storage. | [Integration contract](docs/rot.md) · [Evaluation package](docs/rot-package.md) |
| **Quarc Crypto** | An APB mailbox for ML-KEM-768 operations. Hardware enforces key usage and keeps private keys in volatile slots. | [Mailbox](docs/crypto-mailbox.md) · [Evaluation package](docs/crypto-package.md) |
| **Quarc SE** | A standalone FPGA prototype with a dedicated Ibex processor, fixed-ROM boot checks and 16 locked memory protection regions. | [Boot sequence](docs/boot.md) · [Key isolation](docs/key-slots.md) |

In the [private ML-KEM engine](docs/key-slots.md), firmware exchanges public keys, ciphertexts and status. Session shares stay in hardware. The separate C reference uses CPU memory.

The standalone board remains in Manufacturing until trusted provisioning is available. Persistent rollback protection, signed field updates, ML-DSA-65 and a secure host channel are [development goals](docs/ip-family.md). See the [security comparison](docs/security-comparison.md) for the limits of the current prototypes.

## Quick start

Run the managed RoT simulation with Git, GNU Make, Verilator and Icarus Verilog. No FPGA or RISC-V toolchain is required.

```sh
git clone --recurse-submodules https://github.com/absmach/quarc.git
cd quarc
make -j1 test-rot-managed
```

The test interrupts factory initialization, resumes it, restores policy after cold reset and checks that an older firmware version is rejected. Look for this line in the output.

```text
PASS: managed RoT factory isolation, interrupted init, cold restore and rollback
```

With a C compiler, run the ML-KEM reference known-answer test on the host.

```sh
make -C tools/host_test run
```

For the packaged IP, follow the [RoT](docs/rot-package.md) or [Crypto](docs/crypto-package.md) prerequisites, then run `make -j1 test-rot-package` or `make -j1 test-crypto-package`. Each target tests a fresh extraction of its draft archive.

## Explore Quarc

- [Architecture](docs/architecture.md) · [IP strategy](docs/ip-family.md) · [Technical decisions](docs/ip-decisions.md)
- [Simulation, formal checks and FPGA builds](docs/guides/development.md) · [ULX3S Crypto loopback](docs/guides/ulx3s-crypto.md)
- [BeagleV-Fire bring-up](docs/guides/beaglev-fire-bringup.md) · [Gateware build and verification](docs/guides/gateware-build-flash.md)
- [Documentation index](docs/README.md) · [Implementation plan](docs/implementation-plan.md) · [Product requirements](docs/prd.md)

## License

RTL and gateware use the [CERN Open Hardware Licence v2 – Permissive](LICENSE-HARDWARE). Firmware, tools, scripts, testbenches and documentation use [Apache 2.0](LICENSE).
