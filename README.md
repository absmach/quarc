<div align="center">

<h1><img src="docs/assets/quarc.svg" width="344" alt="Quarc"></h1>

**Open hardware for secure boot and post-quantum cryptography**

Developed by [Abstract Machines](https://absmach.eu/)

[![CI](https://github.com/absmach/quarc/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/absmach/quarc/actions/workflows/ci.yml)
[![RTL license](https://img.shields.io/badge/RTL-CERN--OHL--P--2.0-087f85)](LICENSE-HARDWARE)
[![Software license](https://img.shields.io/badge/Software-Apache--2.0-2563eb)](LICENSE)

[Quick start](#quick-start) · [IP family](#ip-family) · [Features](#features-and-verification) · [Physical design](#physical-design) · [Documentation](docs/README.md) · [Roadmap](docs/roadmap.md)

</div>

Quarc gives SoC designers hardware control over **which firmware can run** and **how private keys can be used**. The three configurations share SystemVerilog IP and expose different integration interfaces.

## IP family

| Configuration | What it provides | Start here |
| --- | --- | --- |
| **Quarc RoT** | CPU-independent boot authorization, lifecycle control and rollback protection. The host supplies trusted verification and protected storage. | [Integration contract](docs/rot.md) · [Evaluation package](docs/rot-package.md) |
| **Quarc Crypto** | CPU-independent ML-KEM-768 over APB4 with hardware command sequencing and private key slots. The authenticated channel is a separate RTL configuration. | [Hardware interface](docs/crypto-core.md) · [Evaluation archives](docs/crypto-package.md) |
| **Quarc SE** | Standalone secure element with a dedicated Ibex, fixed-ROM boot checks and 16 locked PMP regions. | [SE integration](docs/se-integration.md) · [Boot sequence](docs/boot.md) · [Key isolation](docs/key-slots.md) · [F-RAM prototype](docs/guides/ulx3s-policy.md) |

### Product architecture

| Component | Quarc RoT | Quarc Crypto | Quarc SE |
| :--- | :---: | :---: | :---: |
| Boot guard | ✅ | Inherited | Inherited |
| Lifecycle and anti-rollback | ✅ | Inherited | Inherited |
| ML-KEM-768 | — | ✅ | Inherited |
| ML-DSA-65 | — | ✅ | Inherited |
| AES-256-GCM | — | ✅ | Inherited |
| X25519 and HKDF | — | ✅ | Inherited |
| TRNG interface and HMAC_DRBG | — | ✅ | Inherited |
| Hardware key slots | — | ✅ | Inherited |
| Hardware command controller | — | ✅ | Inherited |
| Dedicated Ibex | — | — | ✅ |
| Locked PMP | — | — | ✅ |
| Private boot ROM | — | — | ✅ |
| 32 KiB processor RAM | — | — | ✅ |
| Private firmware | — | — | ✅ |
| External host SPI | — | — | ✅ |

✅ Native component · **Inherited** Shared IP in the target design · **—** Outside this configuration

- **RoT** supplies boot and lifecycle policy. Embedded Crypto accepts those decisions from the trusted host fabric.
- **Crypto** runs without a processor. Signing, encrypted sessions and the private random generator have [separate evaluation builds](#features-and-verification).
- **SE** adds Ibex and private memory. The [integrated simulation](docs/se-integration.md#hardware-command-dispatch) runs the ML-KEM controller alongside Ibex. The [SE host simulation](docs/se-integration.md#se-host-profile) boots Ibex, enrolls a volatile identity and exchanges encrypted status over SPI. An injected CPU alert revokes the session. The [alert controller](docs/se-integration.md#host-alerts-and-cleanup) holds Ibex in reset while five channel clients clean up. Hardware overwrites and verifies 32 KiB of private RAM, both CPU SHA-3 shares and all 512 CPU NTT coefficients.

**Project status** · Quarc is pre-silicon. The results below come from simulation, formal checks, FPGA place and route, and SKY130 HD physical design. Board validation, silicon characterization and independent security review remain open.

## Physical design

Select any image for a full-resolution view. The RoT and Crypto galleries show routed GDSII rendered in KLayout at independent scales. The standalone SE diagrams show placement and global routing congestion from OpenROAD.

### Quarc RoT

Five Quarc RoT layouts meet **25 MHz across five SKY130 HD cell timing corners**. The combined boot controller brings together managed policy, SPI NOR storage and a locked 256-byte image window. The [Ibex simulation](docs/rot-boot.md#combined-controller-on-ibex) checks signed recovery, replacement and cold boot over SPI.

| [RoT policy core](docs/rot-corners.md) | [Managed RoT](docs/rot-managed-asic.md) | [SPI NOR controller](docs/rot-nor-asic.md) | [Combined boot](docs/rot-combined-asic.md) | [Policy counter](docs/policy-counter-asic.md) |
| :---: | :---: | :---: | :---: | :---: |
| [![OpenROAD routing for the Quarc policy core](docs/assets/quarc_rot_v1.png)](docs/assets/quarc_rot_v1.png) | [![OpenROAD routing for the managed Quarc root of trust](docs/assets/quarc_rot_managed.png)](docs/assets/quarc_rot_managed.png) | [![OpenROAD routing for the SPI NOR controller](docs/assets/quarc_rot_nor_storage.png)](docs/assets/quarc_rot_nor_storage.png) | [![OpenROAD routing for the combined boot controller](docs/assets/quarc_rot_boot.png)](docs/assets/quarc_rot_boot.png) | [![OpenROAD routing for the policy counter](docs/assets/quarc_policy_counter.png)](docs/assets/quarc_policy_counter.png) |
| 331.645 × 331.645 µm | 413.055 × 413.055 µm | 295.165 × 295.165 µm | 843.650 × 843.650 µm | 277.060 × 277.060 µm |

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

A separate [2 KiB SRAM prototype](docs/rot-sram.md) expands the staging window eightfold. Its routed layout meets 25 MHz at the typical corner with +9.286 ns setup and +0.079 ns hold slack. SRAM design-rule and transistor-level verification remain open.

### Quarc Crypto

The [APB4 core](rtl/crypto/quarc_crypto.sv) implements command dispatch, public data transfers and completion in SystemVerilog. The [CPU-independent top](docs/crypto-core.md#ecp5-evaluation) routed at **39.61 MHz** on ECP5-85K. Its ASIC area and timing remain open.

Three blocks from the [ML-KEM-768 engine](rtl/kem_engine.sv) meet **25 MHz at the typical SKY130 HD corner**. Each was synthesized and routed independently.

| SKY130 HD | [NTT modular multiplier](rtl/ntt_mulmod.sv) | [Masked noise sampler](rtl/cbd_masked.sv) | [Mask generator](rtl/mask_prng.sv) |
| --- | :---: | :---: | :---: |
| Routed layout | [![OpenROAD routing for the NTT modular multiplier](docs/assets/quarc_crypto_ntt_mulmod.png)](docs/assets/quarc_crypto_ntt_mulmod.png) | [![OpenROAD routing for the masked noise sampler](docs/assets/quarc_crypto_cbd_masked.png)](docs/assets/quarc_crypto_cbd_masked.png) | [![OpenROAD routing for the mask generator](docs/assets/quarc_crypto_mask_prng.png)](docs/assets/quarc_crypto_mask_prng.png) |
| Block dimensions | 199.125 × 199.125 µm | 180.520 × 180.520 µm | 250.575 × 250.575 µm |
| Worst setup slack at 25 MHz | +30.058 ns | +26.677 ns | +28.249 ns |
| Worst hold slack at 25 MHz | +0.085 ns | +0.097 ns | +0.092 ns |

All three layouts have zero routing and antenna violations. KLayout reported zero design-rule violations and matched each layout to its schematic.

### Quarc SE

OpenROAD completed **global routing** for the [standalone SE prototype](docs/se-silicon.md#placing-buffers-beside-the-address-pins) under a 25 MHz constraint. The 3.54 × 4.23 mm SKY130 HD layout contains **142,891 standard cells and 43 SRAM macros**, including 32 KiB of processor RAM.

<p align="center">
  <a href="docs/assets/quarc_se_edges_hold.png"><img src="docs/assets/quarc_se_edges_hold.png" width="360" alt="Standalone Quarc SE placement after hold repair, with logic and 43 SRAM macros"></a>
  <a href="docs/assets/quarc_se_edges_route.png"><img src="docs/assets/quarc_se_edges_route.png" width="360" alt="Standalone Quarc SE global routing congestion, with horizontal markers in yellow and vertical markers in red"></a>
  <br>
  <em>Placement after hold repair and global routing congestion from the same OpenROAD run</em>
</p>

| Standalone SE at 25 MHz | After hold repair | Global routing estimate |
| --- | ---: | ---: |
| Worst setup slack | +6.9142 ns | +2.9700 ns |
| Worst hold slack | +0.0948 ns | −0.2908 ns |

Placement and power connectivity checks passed. OpenROAD generated routing guides for 141,681 nets with congestion allowed. Metal 2 accounted for 71,741 of 97,225 overflow units. **Physical closure remains open.** Congestion, hold timing and electrical violations still need repair before detailed routing and final GDSII.

The [earlier 45-SRAM Ibex reference](docs/crypto-layout.md) is a separate SE development build.

### FPGA timing

All four ECP5-85K configurations met the **25 MHz target** in separate out-of-context builds. These post-route estimates cover internal paths. Board validation remains open.

| Configuration | Routed Fmax | Setup slack at 25 MHz |
| --- | ---: | ---: |
| [RoT policy core](docs/rot-ecp5.md) | 72.42 MHz | +26.19 ns |
| [Extended RoT](docs/rot-ecp5.md) | 45.67 MHz | +18.10 ns |
| [Crypto APB4 ML-KEM service](docs/crypto-core.md#ecp5-evaluation) | 39.61 MHz | +14.75 ns |
| [Crypto authenticated channel with watchdog](docs/channel.md#ecp5-integration-measurements) | 28.69 MHz | +5.14 ns |

<details>
<summary><strong>Reproduce the layouts, checks and images</strong></summary>

For the standalone SE, follow the [SKY130 SRAM preparation steps](docs/se-silicon.md#32-kib-se-with-sky130-srams). Reproduce the [nearest-edge address buffer experiment](docs/se-silicon.md#placing-buffers-beside-the-address-pins) and render both diagrams with `rsvg-convert`.

```sh
make -j1 grt-asic-se-edges
for stage in hold route; do
    python3 scripts/se_floorplan_svg.py --work build/se-edges --stage "$stage"
    rsvg-convert -w 1600 "build/se-edges/$stage.svg" -o "docs/assets/quarc_se_edges_$stage.png"
done
```

For the routed blocks, follow the [tool prerequisites](docs/rot-corners.md#reproduction). Run from the repository root with Docker available. The block builds use one CPU each.

```sh
make -j1 check-asic-rot-mc
make -j1 check-asic-rot-managed
make -j1 check-asic-rot-nor
make -j1 check-asic-rot-boot
make -j1 check-asic-rot-counter
make -j1 render-asic-rot-counter
scripts/asic_rot.sh render
scripts/asic_crypto.sh
```

Run `scripts/asic_crypto.sh render` to recheck existing Crypto results and regenerate the images. For the routed blocks, the [renderer](scripts/render_rot.py) reads the final GDSII files and writes the PNGs in [docs/assets](docs/assets). Blue shows local interconnect and the first two metal layers, turquoise shows metal 3, and gold and copper show metals 4 and 5.

</details>

## Features and verification

| Capability | What has been demonstrated |
| --- | --- |
| Boot and memory protection | The [standalone SE](docs/boot.md) measures the version and fixed ROM with SHA3-256 before releasing Ibex. Sixteen locked PMP regions restrict memory access. |
| Lifecycle and rollback | [Managed RoT](docs/rot-managed.md) controls factory initialization, policy recovery and the minimum firmware version. Tests cover interrupted writes, [signing-key retirement](docs/rot-retire.md) and [OTP-backed selection](docs/policy-counter.md) with modeled storage. |
| Signed firmware | The [Ibex reference integration](docs/rot-boot.md) exercises signed A/B trial boot, confirmation, fallback and recovery. An [optional ML-DSA-65 boot profile](docs/mldsa-boot.md) gates instruction fetch in simulation. |
| ML-KEM-768 | The [private hardware engine](docs/key-slots.md) generates keys, encapsulates and decapsulates. Firmware exchanges public data and status. Private keys and session shares stay in hardware. The separate C reference uses CPU memory. |
| ML-DSA-65 | Standalone RTL implements [verification](docs/mldsa-verify.md), [key generation and signing](docs/mldsa-sign.md). OpenSSL verified simulated signatures. The [managed signer](docs/managed-sign.md) adds a volatile slot and one-shot authorization. |
| Random generation | The [optional private path](docs/crypto-random.md) combines SHA-256 conditioning and HMAC_DRBG with reseeding. The physical noise source still needs qualification. |
| Persistent keys | The [encrypted record prototype](docs/key-record.md) protects ML-KEM slot 1 with AES-256-GCM and tests recovery after interrupted writes. Its SPI F-RAM profile uses an FPGA-resident wrapping key and anchor. |
| Hybrid sessions | The [experimental channel](docs/channel.md) combines ML-KEM-768 and X25519, authenticates both peers with ML-DSA-65 and derives directional keys with [HKDF-SHA-256](docs/session.md). AES-256-GCM traffic starts after key confirmation. |
| Host software | The [C99 APB driver](docs/crypto-mailbox.md#portable-c-driver) supports polling and interrupts. The [Python client](docs/channel.md#experimental-python-host) and [SPI adapter](docs/se-spi.md) completed a simulated handshake and encrypted status exchange using test enrollment and entropy. |

The [CPU-independent APB test](tb/tb_quarc_crypto.sv) checks known answers, slot permissions, lifecycle changes, revocation and timeout. The [earlier evaluation baseline](docs/crypto-baseline.md) records the Ibex reference and channel results. The optional profiles above are separate builds. The [standalone SE](docs/ip-family.md) still needs trusted provisioning, persistent rollback protection, signed field updates, host-accessible signing and whole-chip wipe confirmation. Its FPGA image stays in Manufacturing. See the [security comparison](docs/security-comparison.md) for prototype limits.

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

Run the CPU-independent APB service with Verilator and Python 3 using `make -j1 test-crypto-core`. This target needs no Ibex checkout or RISC-V toolchain.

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
