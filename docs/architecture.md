# Quarc — Architecture & Technical Reference

This reference describes the standalone SE target and prototype. Use the
[family strategy](ip-family.md) and [technical decisions](ip-decisions.md)
for reusable profiles. The [roadmap](roadmap.md) tracks remaining SE work.

SoC architecture, deployment partitioning, measured budgets, memory map,
command set, security properties, toolchain, and conventions.

Requirements and rationale are in [`prd.md`](prd.md); phase-by-phase build
tasks in [`implementation-plan.md`](implementation-plan.md).

---

## What Is Quarc

Quarc is a post-quantum Secure Element (SE): a cryptographic coprocessor targeting the [ULX3S](https://radiona.org/ulx3s/) open-hardware FPGA board (Lattice ECP5-85K). It integrates with a host MCU via SPI, provides hardware-accelerated post-quantum cryptographic operations (ML-KEM-768 and ML-DSA-65 per NIST FIPS 203/204), stores device keys with hardware-enforced usage policy, and serves as the hardware root of trust for IoT devices.

Quarc is the answer to the question: _what does a TROPIC01-class SE look like after the PQC transition?_

### Why PQC Now

Every SE shipping today — Infineon SLx9, NXP SE050, Microchip ATECC608, TROPIC01 — relies on classical cryptography (ECC, RSA) broken by Shor's algorithm on a cryptographically relevant quantum computer. NIST finalised ML-KEM (FIPS 203), ML-DSA (FIPS 204), and SLH-DSA (FIPS 205) in 2024. Migration timelines project mandatory PQC adoption in critical infrastructure by 2030. IoT devices deployed today will outlive that window.

No shipping SE today provides hardware-accelerated PQC. Quarc addresses that gap.

---

## v1 Primary Use Case

**PQC-authenticated firmware OTA update for an IoT gateway**, entirely on the ULX3S + onboard ESP32:

```
1. Factory: Quarc generates ML-DSA keypair in slot 0 (device identity)
2. Factory: Device verification key registered with update server
3. Field:   Update server signs new firmware with its ML-DSA key
4. Field:   Host initiates encrypted session (CHANNEL_INIT — Noise IK + ML-KEM hybrid)
5. Field:   Host sends firmware + server signature (FW_UPDATE)
6. Field:   Quarc verifies ML-DSA signature, checks rollback counter
7. Field:   Quarc flashes verified firmware, increments rollback counter
8. Field:   Host requests device attestation (DSA_SIGN over device state)
9. Field:   Update server verifies attestation using registered key
```

---

## SoC Architecture

The diagram shows the longer-term secure element. The current SoC executes
from ROM only. See the [IP block plan](ip-block-plan.md) and
[security comparison](security-comparison.md) for the current priorities.

```
Host MCU (STM32 / ESP32)
    │
    │ SPI — Noise IK encrypted channel (ML-KEM-768 + X25519 hybrid)
    ▼
┌────────────────────────────────────────────────────┐
│                 QUARC SoC (ECP5-85K)               │
│                                                    │
│  Boot ROM (immutable, synthesis-time loaded)       │
│    → PMP configure + lock (16 regions)             │
│    → TRNG startup health test                      │
│    → ML-DSA verify firmware + rollback check       │
│    → jump to firmware                              │
│                                                    │
│  Ibex RV32IMC  ←→  Wishbone-lite bus (~200 lines)  │
│       │                                            │
│  [Crypto]           [Memory]       [Peripherals]   │
│  Keccak engine      IRAM (BRAM)    UART (dev only) │
│   (shared: SHA-3,   DRAM (BRAM)   Timer/WDT        │
│    DRBG, ML-KEM    Boot ROM       Lifecycle reg    │
│    via MMIO)        Data RAM       Rollback ctr    │
│  SHA-3 wrapper                     GPIO            │
│  NTT engine (MMIO)                                │
│  TRNG + DRBG                                       │
└────────────────────────────────────────────────────┘

```

**Current Ibex build.** The [private ML-KEM engine](key-slots.md) has its own
masked sponge, NTT cores and scratch memories. Ibex can stream public data
through the key enforcer's command page. The slot memory has no CPU mapping.
The separate C regression uses CPU-accessible RAM and accelerators.

### Synthesis and FPGA partition

See [synthesis and verification](key-slots.md#synthesis-and-verification)
for the current ECP5 resource counts. The older 149,551 LUT4 result used
the standalone Verilog controller. The 18,832 LUT4 bring-up result omitted
hardware ML-KEM. Neither describes the current SystemVerilog SoC.

The BeagleV-Fire cape tests individual accelerators. The separate C
reference drives SHA-3 and NTT over MMIO and handles shares in CPU RAM.
The Ibex hardware loopback uses `fw/boot_mlkem.S` to issue commands to
`kem_private.sv`. The engine handles the entire ML-KEM operation, including
sampling, key storage and implicit rejection. ML-DSA, lifecycle control,
anti-rollback and the host channel remain integration work.

### FPGA targets

| Board        | FPGA                                   | Flow                           | Partition                                                                             | Status                                                                                                                                                                                    |
| ------------ | -------------------------------------- | ------------------------------ | ------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| BeagleV-Fire | Microchip PolarFire MPFS025T (23k LEs) | Microchip Libero (PDC pins)    | Step 1: crypto in C (`mlkem_sw.c` over sha3+ntt MMIO); no hw ML-KEM/ML-DSA controller | Cape gateware built + flashed; SHA-3 + fwd/inv NTT verified on silicon; **NTT basemul timing closure open** (see [`guides/gateware-build-flash.md`](guides/gateware-build-flash.md) §6.4) |
| ULX3S        | Lattice ECP5-85K (84k LUTs)            | yosys + nextpnr-ecp5 + ecppack | Ibex, PMP, private ML-KEM engine and key slots | The Manufacturing build with retained policy and ROM verification met 25 MHz at 26.02 MHz after routing. Board test pending.                                                                                                                                              |

For the BeagleV-Fire (Step 1), the SE runs in the PolarFire fabric and is driven
by the SoC's own RISC-V cores (Linux) over an AXI/SPI bridge, replacing the
external-MCU host of the ULX3S setup. ML-KEM runs in C on the fabric soft core,
so the fabric footprint stays under the 23k-LUT budget. When the ULX3S is
available (Step 2), the 84k LUTs absorb the hardware crypto controllers and the
C layer reverts to orchestration.

---

## Current Ibex memory map

`fw/pmp.h` locks all 16 entries, including the ten unused entries, and sets
MMWP and MML. The CPU runs in machine mode. The bus independently restricts
fetches to ROM and rejects unmapped pages inside the two MMIO windows.

```
0x0000_0000  32 KiB   Boot ROM       R-X  PMP 0
0x0001_4000  16 KiB   Data RAM       RW-  PMP 1
0x0001_8000  16 KiB   Data RAM       RW-  PMP 2
0x0002_0000   4 KiB   Reserved keys  ---  PMP 3, no bus mapping
0x1000_0000   4 KiB   Crypto         RW-  PMP 4
    0x1000_0000 SHA-3, 0x1000_0400 KUE, 0x1000_0500 TRNG,
    0x1000_0600 lifecycle status (read only), 0x1000_0700 boot, 0x1000_0800 NTT
    0x1000_0900 private mailbox service (QUARC_CRYPTO build only)
0x2000_0000   4 KiB   Peripherals    RW-  PMP 5
    0x2000_0100 UART, 0x2000_0200 timer/watchdog
```

Each listed MMIO device occupies 256 bytes. The KUE page carries the hardware ML-KEM commands. The [boot page](boot.md) exposes the version floor, measured version and one-shot confirmation. SPI has no CPU mapping.

Firmware that enables the watchdog must write `WDT_LOAD` (0x2000_0210) at least
every 100 ms. Otherwise the processor and bus are reset and the ROM is measured
again. Once enabled it stays on and its period is locked until the next reset.
It does not clear cold-only state such as a latched alarm. The crypto service
firmware enables it. After a trap, such as an entropy alarm, it keeps servicing
the watchdog so that the stop lasts until an external reset. The other ROM images do not.

---

## Proposed SPI Command Set

The planned interface requires a Noise IK session except for `CHANNEL_INIT` and hardware lifecycle checks for every command. See the [current command page](key-slots.md#cpu-interface) for the implemented interface.

| ID   | Command         | Description                                                                 |
| ---- | --------------- | --------------------------------------------------------------------------- |
| 0x01 | `PING`          | Liveness check; returns firmware version, lifecycle state, TRNG health      |
| 0x02 | `GET_RANDOM`    | Return up to 64 bytes from DRBG                                             |
| 0x10 | `KEM_KEYGEN`    | Generate ML-KEM-768 keypair; dk stored in slot                              |
| 0x11 | `KEM_ENCAP`     | Encapsulate with provided ek and return ciphertext, keeping the session in hardware             |
| 0x12 | `KEM_DECAP`     | Decapsulate using slot dk (KUE enforces DECAP_ONLY)                         |
| 0x20 | `DSA_KEYGEN`    | Generate ML-DSA-65 keypair; sk stored in slot                               |
| 0x21 | `DSA_SIGN`      | Sign message hash using slot sk (KUE enforces SIGN_ONLY)                    |
| 0x22 | `DSA_VERIFY`    | Verify signature using provided vk                                          |
| 0x30 | `STORE_KEY`     | Import key into slot (encrypted via channel)                                |
| 0x40 | `GET_STATUS`    | Lifecycle state, TRNG health, boot status, slot occupancy, rollback counter |
| 0x50 | `SECURE_ERASE`  | Destroy all key material                                                    |
| 0x60 | `FW_UPDATE`     | Deliver firmware (ML-DSA verified + rollback checked before flash)          |
| 0x70 | `SET_LIFECYCLE` | Advance lifecycle state (one-way)                                           |
| 0x80 | `CHANNEL_INIT`  | Initiate Noise IK handshake                                                 |

---

## Device Lifecycle

```
MANUFACTURING ──→ PROVISIONED ──→ LOCKED
                         │            │
                         └──→ RMA ←───┘
```

The [lifecycle controller](key-slots.md#lifecycle) gates key commands and
requests private erasure on RMA. The board has no trusted provisioning
controller yet. The rollback block gates execution after [ROM verification](boot.md). Both retain state across warm resets only.

---

## Target security properties

| Property                                 | Mechanism                                                                    |
| ---------------------------------------- | ---------------------------------------------------------------------------- |
| Key material never leaves trust boundary | KUE DMA-only; PMP Region 3 blocks firmware; bus decoder proof passes    |
| Firmware cannot read key bytes           | Hardware key usage policy (KUE RTL), not firmware convention                 |
| Boot integrity                           | ML-DSA signature verified by Boot ROM before any firmware executes           |
| Anti-rollback                            | Monotonic counter in Boot ROM address space; firmware cannot write           |
| Entropy assurance                        | TRNG with SP 800-90B RCT + APT in RTL; hard halt on failure                  |
| Quantum resistance                       | ML-KEM-768 (FIPS 203) + ML-DSA-65 (FIPS 204) for all new operations          |
| Channel security                         | Noise IK with ML-KEM + X25519 hybrid; AES-256-GCM; forward secrecy           |
| NTT residual leakage                     | Scratchpad zeroed in RTL after every operation; OP_DONE gated on zeroization |
| Lifecycle integrity                      | RTL state machine; no backward transition possible                           |

---

## Performance Targets (50 MHz on ECP5-85K)

| Operation         | Quarc target | pqm4 baseline (M4 @ 168 MHz) | Min speedup |
| ----------------- | ------------ | ---------------------------- | ----------- |
| ML-KEM-768 KeyGen | < 0.5 ms     | ~1.5 ms                      | ≥ 3×        |
| ML-KEM-768 Encaps | < 0.5 ms     | ~1.7 ms                      | ≥ 3×        |
| ML-KEM-768 Decaps | < 0.5 ms     | ~1.8 ms                      | ≥ 3×        |
| ML-DSA-65 KeyGen  | < 2 ms       | ~6 ms                        | ≥ 3×        |
| ML-DSA-65 Sign    | < 5 ms       | ~12 ms                       | ≥ 2×        |
| ML-DSA-65 Verify  | < 2 ms       | ~5 ms                        | ≥ 2×        |

---

## Formal Verification Targets

- **Bus decoder** — no address maps to two slaves; no unmapped access returns data; key store always returns bus_err
- **Keccak** — `done` asserts exactly 24 cycles after `start`
- **TRNG health** — RCT triggers within 13 cycles of stuck-bit fault; `health_fail` cannot be cleared without reset
- **PMP config** — `boot_complete` never asserts before all PMP LOCK bits set
- **KUE policy** — SIGN_ONLY slot cannot be used for DECAP; NO_EXPORT key bytes never appear on bus_rdata
- **Lifecycle FSM** — state never decreases; RMA state is absorbing

---

## Toolchain

100% open-source. No Vivado, no Quartus.

| Tool                                                           | Purpose                                        |
| -------------------------------------------------------------- | ---------------------------------------------- |
| [sv2v](https://github.com/zachjs/sv2v)                         | Convert Ibex SystemVerilog → Verilog for Yosys |
| [Yosys](https://yosyshq.net/yosys/)                            | RTL synthesis (`synth_ecp5 -abc9`)             |
| [nextpnr-ecp5](https://github.com/YosysHQ/nextpnr)             | Place and route                                |
| [ecppack](https://github.com/YosysHQ/prjtrellis)               | Bitstream generation                           |
| [openFPGALoader](https://github.com/trabucayre/openFPGALoader) | Program ULX3S                                  |
| [Icarus Verilog](http://iverilog.icarus.com/)                  | Functional simulation                          |
| [Verilator](https://verilator.org/)                            | Fast regression simulation                     |
| [SymbiYosys](https://symbiyosys.readthedocs.io/)               | Formal verification (BMC + k-induction)        |
| [GTKWave](http://gtkwave.sourceforge.net/)                     | Waveform viewer                                |
| riscv32-unknown-elf-gcc                                        | Firmware compiler (`march=rv32imc`)            |

Run `scripts/get_oss_cad.sh DIR` and `scripts/get_sv2v.sh DIR` to install the
same pinned versions as CI. Other versions can reject or misread the sources.
The RISC-V GCC comes from your Linux distribution.

## Build & Development Commands

```bash
# One-time: fetch Ibex submodule
git submodule update --init --recursive

# Simulation (individual module)
make sim-keccak
make sim-ntt
make sim-mlkem
make sim-mldsa

# Full SoC simulation
make sim

# Synthesis (reports LUT count)
make synth

# Place and route (reports Fmax)
make pnr

# Generate bitstream
make bitstream

# Program ULX3S
make prog

# Formal verification (all targets)
make formal

# Individual formal target
make formal-bus_decoder
make formal-kue_policy

# KAT vectors
python3 scripts/run_kat.py --suite sha3
python3 scripts/run_kat.py --suite mlkem768
python3 scripts/run_kat.py --suite mldsa65

# TRNG statistical tests
python3 scripts/run_sp80022.py

# Clean build artifacts
make clean
```

---

## RTL Coding Conventions

- Write new RTL in **SystemVerilog**. Keep Ibex upstream sources in `ibex/`.
  Generate Verilog with sv2v where required by downstream tools.
- One module per file, max 500 lines per file
- Portable ASIC RTL needs explicit cold initialization. Track FPGA initialization dependencies in the profile manifest.
- No `$display`, `$finish`, `$dumpvars` in synthesizable RTL
- No FPGA-specific primitives in core logic — inferred only
- All constants via `parameter` — no magic numbers
- Module hierarchy max depth: 4 levels

---

## Repository Structure

```
quarc/
├── Makefile
├── boards/
│   ├── ulx3s.lpf          # ULX3S ECP5-85K pin constraints
│   └── beaglev-fire/      # BeagleV-Fire cape gateware + board tools
│       ├── gateware/
│       │   ├── QUARC-CAPE.yaml         # build config for the openbeagle fork/CI
│       │   ├── sources/.../CAPE/QUARC/ # cape HDL (CAPE.v, apb_quarc.v, sha3, ntt, keccak…)
│       │   ├── patches/                # HSS (0001–0005) + MSS (.vh copy) build patches
│       │   └── tb_apb_quarc.sv         # 269-check APB cape testbench
│       └── tools/board/                # devmem_probe, quarc_kat, bench_sha3/ntt, verify_quarc_cape.sh
├── docs/                  # all documentation
├── ibex/                  # Git submodule — do not edit
│   └── rtl/               # Ibex SystemVerilog sources
├── rtl/                   # SystemVerilog sources and legacy blocks
│   ├── top.sv              # SoC top-level
│   ├── bus.sv              # Wishbone-lite bus + address decoder
│   ├── boot_rom.sv         # Immutable boot ROM
│   ├── data_ram.sv         # 16 KiB Data RAM (0x0001_4000)
│   ├── keccak.v           # Keccak-f[1600] permutation
│   ├── keccak_engine.v    # Shared permutation engine (SHA-3 + DRBG clients)
│   ├── sha3.v             # SHA-3/SHAKE wrapper
│   ├── ntt.v              # Shared NTT/iNTT engine (q=3329, q=8380417)
│   ├── mlkem.v            # ML-KEM-768 controller
│   ├── mldsa.v            # ML-DSA-65 controller
│   ├── trng.sv             # TRNG (ring oscillators + SP 800-90B health tests)
│   ├── drbg.v             # SHAKE-256 DRBG
│   ├── kue.v              # Key Usage Enforcer
│   ├── keystore.v         # Key store controller (BRAM-backed, DMA-only)
│   ├── lifecycle.sv        # Device lifecycle state machine
│   ├── rollback.sv         # Monotonic anti-rollback counter
│   ├── spi_slave.v        # SPI slave interface
│   ├── uart.sv             # UART debug (disabled in production bitstream)
│   └── timer.sv            # RISC-V mtime/mtimecmp + 100ms watchdog
├── tb/                    # Testbenches (SystemVerilog allowed here)
├── formal/                # SymbiYosys formal verification (.sby files)
├── fw/                    # Firmware — bare metal C, no OS
│   ├── main.c
│   ├── cmd.c / cmd.h      # SPI command dispatcher (14 commands)
│   ├── kue.c / kue.h      # KUE driver
│   ├── crypto.c / crypto.h
│   ├── lifecycle.c
│   ├── noise.c / noise.h  # Noise Protocol IK (hybrid ML-KEM + X25519)
│   ├── aes_gcm.c          # AES-256-GCM channel encryption
│   └── hal.h              # Hardware register map
├── kat/                   # NIST Known Answer Test vectors (sha3/, mlkem768/, mldsa65/, aes_gcm/, drbg/)
├── scripts/               # run_kat.py, run_sp80022.py, gen_fw_header.py, integration_test.py, ota_demo.py, soak_test.py
├── tools/
│   ├── host_test/         # software-model KAT harness (make run -> "HOST KAT: PASS")
│   └── board/             # BeagleV-Fire: devmem_probe, quarc_kat, bench_sha3/ntt, verify_quarc_cape.sh
└── build/                 # Generated — gitignored
```

---

## v1 Acknowledged Limitations

- **No OTP** — key store is BRAM-backed; keys are lost on power cycle. OTP planned for v2.
- **No PUF** — device identity is software-provisioned in v1. PUF planned for v2.
- **Partial side-channel masking** — the ML-KEM and SHA-3 private path uses first-order masking, checked in simulation only. ML-DSA, AES-GCM and X25519 are constant-time but unmasked.
- **No physical tamper resistance** — FPGA cannot implement active shields or voltage glitch detection. ASIC path in v2+.
- **Trust boundary is logical** — on the ULX3S FPGA prototype, the boundary is an RTL boundary, not a physical one.

## Roadmap

- **v2 — Hardened SE:** PUF, real OTP/NVM, tamper detection, side-channel countermeasures (Boolean masking), SLH-DSA, Common Criteria EAL4+ path
- **v3 — TEE Root of Trust:** PQC attestation for AMD SEV-SNP / Intel TDX / Arm CCA; sealing keys; PCIe/I3C interface
- **ASIC:** No RTL rewrite required (P5 principle). 40nm or 22nm FD-SOI. FIPS 140-3 Level 3.

---

## Licensing

Quarc is open source under two permissive licenses:

| Content                                                      | License        | File               |
| ------------------------------------------------------------ | -------------- | ------------------ |
| RTL and gateware (`rtl/`, `boards/*/gateware`)               | CERN-OHL-P 2.0 | `LICENSE-HARDWARE` |
| Firmware, tools, scripts, testbenches, formal, documentation | Apache-2.0     | `LICENSE`          |

The Ibex CPU core (`ibex/` submodule) stays under its own Apache-2.0 license
(lowRISC). The synthesizable path uses only permissive-licensed components
(MIT, ISC, BSD, Apache 2.0); no GPL or LGPL in the synthesis path. GPL tools
(Icarus, GTKWave, GCC) apply only to the tool binaries themselves — not to RTL
or firmware produced by them.
