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

Five Quarc RoT layouts meet **25 MHz across five SKY130 HD cell timing corners**. The combined boot controller brings together managed policy, SPI NOR storage and a locked 256-byte image window. The [Ibex simulation](docs/rot-boot.md#combined-controller-on-ibex) checks signed recovery, replacement and cold boot over SPI.

| [RoT policy core](docs/rot-corners.md) | [Managed RoT](docs/rot-managed-asic.md) | [SPI NOR controller](docs/rot-nor-asic.md) | [Combined boot](docs/rot-combined-asic.md) | [Policy counter](docs/policy-counter-asic.md) |
| :---: | :---: | :---: | :---: | :---: |
| [![OpenROAD routing for the Quarc policy core](docs/assets/quarc_rot_v1.png)](docs/assets/quarc_rot_v1.png) | [![OpenROAD routing for the managed Quarc root of trust](docs/assets/quarc_rot_managed.png)](docs/assets/quarc_rot_managed.png) | [![OpenROAD routing for the SPI NOR controller](docs/assets/quarc_rot_nor_storage.png)](docs/assets/quarc_rot_nor_storage.png) | [![OpenROAD routing for the combined boot controller](docs/assets/quarc_rot_boot.png)](docs/assets/quarc_rot_boot.png) | [![OpenROAD routing for the policy counter](docs/assets/quarc_policy_counter.png)](docs/assets/quarc_policy_counter.png) |
| 331.645 × 331.645 µm | 413.055 × 413.055 µm | 295.165 × 295.165 µm | 843.650 × 843.650 µm | 277.060 × 277.060 µm |

KLayout rendered these views from the final OpenROAD GDSII files. Each block fills its frame at a different scale. Select any image to inspect the wiring at full resolution.

| Post-route result | Policy core | Managed RoT | SPI NOR controller | Combined boot | Policy counter |
| --- | ---: | ---: | ---: | ---: | ---: |
| Block footprint | 0.110 mm² | 0.171 mm² | 0.087 mm² | 0.712 mm² | 0.077 mm² |
| Mapped flip-flops | 520 | 882 | 487 | 3,574 | 308 |
| Worst setup slack at 25 MHz | +11.238 ns | +10.881 ns | +5.522 ns | +1.786 ns | +12.639 ns |
| Worst hold slack at 25 MHz | +0.101 ns | +0.064 ns | +0.095 ns | +0.061 ns | +0.104 ns |
| Routing / antenna violations | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| KLayout design-rule violations | 0 | 0 | 0 | 0 | 0 |
| Layout vs. schematic | Match | Match | Match | Match | Match |
| Logic equivalence | Pass | Pass | Pass | Pass | Pass |

These are **pre-silicon block results**. The table uses OpenROAD finish margins. Each layout also passed independent timing checks with five cell libraries and one extracted wiring model. The combined layout uses flip-flops for staging. The protected policy memory, external flash, signature verifier, processor and pads remain outside the layout. Full-chip integration and foundry signoff remain open.

The [standalone SE placement](docs/se-silicon.md#power-placement-and-clock-tree) includes 43 SRAMs and 142,396 standard cells in an exploratory 14.97 mm² window with 32 KiB of CPU RAM. The power connectivity and placement checks pass after clock synthesis and hold repair. Routing and electrical closure remain open.

A separate [2 KiB SRAM prototype](docs/rot-sram.md) expands the staging window eightfold. Its routed layout meets 25 MHz at the typical corner with +9.286 ns setup and +0.079 ns hold slack. SRAM design-rule and transistor-level verification remain open.

<details>
<summary><strong>Reproduce the layouts, checks and images</strong></summary>

Follow the [tool prerequisites](docs/rot-corners.md#reproduction). Run from the repository root with Docker available. The builds use one CPU each and can take several hours.

```sh
make -j1 check-asic-rot-mc
make -j1 check-asic-rot-managed
make -j1 check-asic-rot-nor
make -j1 check-asic-rot-boot
make -j1 check-asic-rot-counter
make -j1 render-asic-rot-counter
scripts/asic_rot.sh render
```

The [renderer](scripts/render_rot.py) reads all four final GDSII files and writes the PNGs in [docs/assets](docs/assets). Blue shows local interconnect and the first two metal layers, turquoise shows metal 3, and gold and copper show metals 4 and 5.

</details>

## IP family

| Configuration | What it provides | Start here |
| --- | --- | --- |
| **Quarc RoT** | CPU-independent boot authorization, lifecycle control and rollback protection. The host supplies trusted verification and protected storage. | [Integration contract](docs/rot.md) · [Evaluation package](docs/rot-package.md) |
| **Quarc Crypto** | An APB mailbox for ML-KEM-768 operations. Hardware enforces key usage and keeps private keys in volatile slots. | [Mailbox](docs/crypto-mailbox.md) · [Evaluation package](docs/crypto-package.md) |
| **Quarc SE** | A standalone FPGA prototype with a dedicated Ibex processor, fixed-ROM boot checks and 16 locked memory protection regions. | [Boot sequence](docs/boot.md) · [Key isolation](docs/key-slots.md) · [F-RAM prototype](docs/guides/ulx3s-policy.md) |

In the [private ML-KEM engine](docs/key-slots.md), firmware exchanges public keys, ciphertexts and status. Session shares stay in hardware. The separate C reference uses CPU memory.

The [experimental channel](docs/channel.md) combines ML-KEM-768 and X25519, authenticates both peers with ML-DSA-65 and gates AES-256-GCM application traffic on key confirmation. The complete channel service with packet watchdog [routed at 28.69 MHz](docs/channel.md#ecp5-integration-measurements) out of context on ECP5-85K, with +5.14 ns slack at 25 MHz. An [experimental Python host](docs/channel.md#experimental-python-host) verified a live exchange over simulated public ports. The protocol still needs independent review and board validation.

The standalone board remains in Manufacturing until trusted provisioning is available. The optional [ML-DSA-65 boot profile](docs/mldsa-boot.md) verifies locked firmware and gates instruction fetch in simulation. The standalone [ML-DSA-65 signer](docs/mldsa-sign.md) generates keys and produces signatures verified by OpenSSL in simulation. Persistent rollback protection, signed field updates, on-device signing and a secure host channel are [development goals](docs/ip-family.md). See the [security comparison](docs/security-comparison.md) for the limits of the current prototypes.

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

For the packaged IP, follow the [RoT](docs/rot-package.md) or [Crypto](docs/crypto-package.md) prerequisites, then run `make -j1 test-rot-package` or `make -j1 test-crypto-package`. For the CPU-independent [authenticated channel](docs/crypto-package.md#standalone-authenticated-channel), run `make -j1 test-channel-package`. Each target tests a fresh extraction of its draft archive.

## Explore Quarc

- [Architecture](docs/architecture.md) · [IP strategy](docs/ip-family.md) · [Technical decisions](docs/ip-decisions.md)
- [Simulation, formal checks and FPGA builds](docs/guides/development.md) · [ULX3S Crypto loopback](docs/guides/ulx3s-crypto.md)
- [BeagleV-Fire bring-up](docs/guides/beaglev-fire-bringup.md) · [Gateware build and verification](docs/guides/gateware-build-flash.md)
- [Documentation index](docs/README.md) · [Implementation plan](docs/implementation-plan.md) · [Product requirements](docs/prd.md)

## License

RTL and gateware use the [CERN Open Hardware Licence v2 – Permissive](LICENSE-HARDWARE). Firmware, tools, scripts, testbenches and documentation use [Apache 2.0](LICENSE).
