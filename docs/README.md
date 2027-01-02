# Quarc documentation

Start with the [IP family strategy](ip-family.md) for the Abstract Machines
portfolio, cumulative product configurations and delivery milestones.
The [technical decisions](ip-decisions.md) explain the trust boundaries.
The [RoT design record](rot-design-record.md) tracks the rationale and recovery examples.

| Document                                                         | Contents                                                                                   |
| ---------------------------------------------------------------- | ------------------------------------------------------------------------------------------ |
| [crypto-core.md](crypto-core.md) | CPU-independent APB4 ML-KEM service and integration contract |
| [crypto-layout.md](crypto-layout.md) | SE development reference with Ibex, SRAM placement and timing limits on SKY130 HD |
| [key-record.md](key-record.md) | Encrypted ML-KEM key records, protected metadata and power-loss tests |
| [key-verification.md](key-verification.md) | Key storage review record |
| [crypto-verification.md](crypto-verification.md) | Crypto review record |
| [se-verification.md](se-verification.md) | SE and bus review record |
| [random-tests.md](random-tests.md) | Random tests against Python models |
| [coverage.md](coverage.md) | How much of the design the tests reach |
| [crypto-random.md](crypto-random.md) | Private SHA-256 conditioner, HMAC_DRBG and FPGA evaluation |
| [crypto-first.md](crypto-first.md) | RoT, Crypto and software work without hardware, then physical qualification |
| [managed-sign.md](managed-sign.md) | Volatile ML-DSA-65 signing, one-shot request authentication, FPGA measurements and optional Crypto SoC integration |
| [rot-boot.md](rot-boot.md) | Signed trial execution from A/B storage on Ibex |
| [se-spi.md](se-spi.md) | SE host SPI framing, Python transport and FPGA timing |
| [se-silicon.md](se-silicon.md) | Standalone product strategy, shuttle fit, measured operation cycles and ASIC clock sweep |
| [production-plan.md](production-plan.md) | Review, test and hardening phases up to production-ready chips |
| [release-plan.md](release-plan.md) | RoT, Crypto and SE milestones and exit criteria |
| [guides/development.md](guides/development.md) | Simulation, formal checks and FPGA builds |
| [crypto-package.md](crypto-package.md) | CPU-independent APB and channel archives, plus the SE development reference |
| [guides/ulx3s-policy.md](guides/ulx3s-policy.md) | Standalone SE FPGA with SPI F-RAM and modeled OTP |
| [guides/ulx3s-crypto.md](guides/ulx3s-crypto.md) | ULX3S Crypto APB loopback, simulation and LED results |
| [crypto-mailbox.md](crypto-mailbox.md) | Draft APB4 host interface, private service handshake and verification |
| [rot-package.md](rot-package.md) | Build and verify the standalone RoT evaluation archive |
| [rot-ecp5.md](rot-ecp5.md) | Matched 25 MHz resource and timing estimates for embedded RoT configurations |
| [rot-storage.md](rot-storage.md) | Shared signing-anchor adapter, exclusive ownership and recovery |
| [rot-managed.md](rot-managed.md) | Factory and runtime ownership of one protected policy port |
| [policy-counter-asic.md](policy-counter-asic.md) | SKY130 HD implementation of the policy counter and serial memory interface |
| [policy-counter.md](policy-counter.md) | OTP-backed bank selection and minimum firmware version |
| [policy-fram.md](policy-fram.md) | SPI F-RAM physical format and controller |
| [policy-nvm.md](policy-nvm.md) | Private protected memory port, publication and reset recovery |
| [rot-combined.md](rot-combined.md) | Combined managed policy, SPI NOR and locked firmware staging |
| [rot-nor.md](rot-nor.md) | SPI NOR bank storage and selector journal |
| [rot-platform.md](rot-platform.md) | Flash bank isolation and independent trial diagnostics |
| [rot-repair.md](rot-repair.md) | Privileged repair, selector recovery and return to normal boot |
| [rot-fallback.md](rot-fallback.md) | Cold-boot fallback and recovery attempt limits |
| [rot-health.md](rot-health.md) | Trial watchdog and independent supervisor decisions |
| [rot-verification.md](rot-verification.md) | RoT and boot review record |
| [rot-recovery.md](rot-recovery.md) | Binding a verified recovery image to the current update |
| [rot-asic.md](rot-asic.md) | OpenROAD flow, timing assumptions and physical design scope |
| [rot-nor-asic.md](rot-nor-asic.md) | SPI NOR controller layout, reset proof and gate simulation |
| [rot-combined-asic.md](rot-combined-asic.md) | Combined boot implementation and staging memory cost |
| [rot-sram.md](rot-sram.md) | 2 KiB OpenRAM staging, routed timing and SRAM verification limits |
| [rot-managed-asic.md](rot-managed-asic.md) | Five-corner managed policy implementation and gate checks |
| [rot-corners.md](rot-corners.md) | Five-corner placement, routing and independent timing replay |
| [rot-slots.md](rot-slots.md) | A/B installation, preferred slot and interruption tests |
| [rot-image.md](rot-image.md) | Volatile image loading, locking and permission checks at fetch |
| [rot-retire.md](rot-retire.md) | Signing-key retirement, recovery eligibility and interruption handling |
| [rot-provision.md](rot-provision.md) | Private factory sequencer, interruption recovery and seal verification |
| [rot-anchors.md](rot-anchors.md) | Optional protected signing-key and revocation reader |
| [rot-rom.md](rot-rom.md) | RV32IMC firmware verifier, private response port, simulation evidence and timeout limits |
| [rot-handoff.md](rot-handoff.md) | Cycle-by-cycle example of abort, recovery, trial and publication |
| [rot.md](rot.md) | Quarc RoT 0.1.0 draft, integration contract and focused verification |
| [prd.md](prd.md)                                                 | Product requirements: objectives, threat model, security policy, test strategy             |
| [implementation-plan.md](implementation-plan.md)                 | Phase-by-phase build plan (Phase 0–8) with acceptance criteria, register maps              |
| [architecture.md](architecture.md)                               | SoC diagram, memory map, SPI command set, measured LUT budgets, toolchain, RTL conventions |
| [guides/beaglev-fire-bringup.md](guides/beaglev-fire-bringup.md) | Board bring-up: host self-test, cape layout, MMIO map, on-board KAT                        |
| [guides/gateware-build-flash.md](guides/gateware-build-flash.md) | Gateware build, flashing, verification, benchmarks, timing investigation                   |

The PRD and implementation plan cover the original SE project. Use the
family strategy for current product scope and the guides for board work.

## Standalone SE status

See the [secure element roadmap](roadmap.md) for milestones and acceptance checks.

The Ibex SoC [verifies its fixed ROM](boot.md) and uses the [private SystemVerilog ML-KEM engine](key-slots.md).
The [ULX3S build](key-slots.md#synthesis-and-verification) with lifecycle
enforcement, retained policy and ROM verification met the 25 MHz constraint at 26.02 MHz after routing. Physical tests are pending.
The [IP block plan](ip-block-plan.md) describes the chip target. The board
results below refer to earlier builds and do not establish timing or security
of the integrated private engine.

The Step 1 crypto fabric is built, flashed, and proven on the BeagleV-Fire FPGA for SHA-3
and the NTT butterflies. The one blocker before end-to-end ML-KEM on hardware
is an NTT basemul setup-timing violation, documented in
[Guide 2 §6.4](guides/gateware-build-flash.md).

Status legend: ✅ verified · 🟡 code complete, awaiting verification · ⚪ not started

| Phase               | Deliverable                            | Key Exit Gate                           | Status                                                                                                                                                         |
| ------------------- | -------------------------------------- | --------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0 — Foundation      | Ibex boots on ULX3S, UART "QUARC v0"   | Physical board test                     | ✅ sim + synth + PnR verified (26.9 MHz)                                                                                                                       |
| 1 — Keccak          | SHA-3/SHAKE engine                     | 100% NIST SHA-3 KAT + SymbiYosys proof  | ✅ 72/72 KAT, formal BMC, bus-wired, firmware self-test passes; **verified on FPGA**                                                                           |
| 2 — Entropy         | TRNG + SHAKE-256 DRBG                  | SP 800-22 pass + DRBG KAT               | 🟡 Health tests simulated. FPGA ring entropy remains unmeasured. |
| 3 — NTT             | Shared NTT/iNTT engine                 | NTT(iNTT(p))==p + zeroization formal    | 🟡 rewritten in SystemVerilog: 970 LUTs, 65.6 MHz on ECP5, 48 random/corner cases plus KATs pass; **needs a new BeagleV-Fire build** to confirm the basemul fix ([Guide 2 §6.4](guides/gateware-build-flash.md)); formal pending |
| 4 — ML-KEM          | ML-KEM-768 + KUE integration           | 100% FIPS 203 KAT + KUE rejection tests | 🟡 Private keygen, encapsulation, decapsulation and implicit rejection tested in RTL. Ibex loopback and [70 NIST samples](crypto-mailbox.md#nist-sample-coverage) passed. Private-key import checks are outside the current interface. |
| 5 — ML-DSA          | ML-DSA-65 + hardware rejection sampler | 100% FIPS 204 KAT + timing at 50 MHz    | 🟡 [Signing](managed-sign.md), key generation and verification pass in simulation, including NIST samples. Unmasked. Not tested on a board |
| 6 — Security Policy | KUE, PMP, lifecycle, rollback formal   | All ten proof targets pass            | 🟡 Lifecycle gates KEM commands. Decoder, KUE, lifecycle and rollback proofs pass. Fixed ROM boot checks pass. [Storage recovery](policy-store.md) gates boot and key access. The locked PMP map and CSR persistence proofs pass. Protected NVM and the end-to-end boot ordering proof remain open. |
| 7 — SPI + Channel   | Noise IK, AES-GCM, all 14 commands     | Encrypted session end-to-end            | 🟡 Authenticated channel and [SE status over SPI](se-spi.md) pass in simulation. The full command set is not implemented. AES-GCM and X25519 are unmasked |
| 8 — Integration     | Secure boot, 24h soak, OTA demo        | All PRD v1.1 Section 9.5 criteria       | ⚪ not started                                                                                                                                                 |

### Board verification checklist (Step 1)

| Check                                    | Result                                  |
| ---------------------------------------- | --------------------------------------- |
| Host self-test (`tools/host_test`)       | ✅ `HOST KAT: PASS`                     |
| Cape gateware builds in Libero           | ✅ `mpfs_bitstream.spi` exported        |
| Flash + reboot into Quarc gateware       | ✅ ID reads `"QUAR"`                    |
| SHA-3 data path on FPGA                  | ✅ Correct & deterministic              |
| Forward/inverse NTT on FPGA              | ✅ 256/256 coefficients correct         |
| Basemul on FPGA                          | ❌ 2/128 pairs wrong — timing violation |
| Full ML-KEM KAT on board (`MLKEM SW OK`) | ❌ Blocked by basemul timing            |

## Related material outside `docs/`

- [`../README.md`](../README.md) — repo overview and quick start.
- [`../boards/beaglev-fire/gateware/`](../boards/beaglev-fire/gateware/) — cape HDL, build config (`QUARC-CAPE.yaml`), HSS/MSS patches, APB testbench.
- [`../rtl/`](../rtl/) — shared RTL (`sha3.v`, `ntt.sv`, `keccak.v`, …).
- [`../fw/mlkem_sw.c`](../fw/mlkem_sw.c) + [`../tools/board/`](../tools/board/) — firmware and board-side test/bench tools.
- `../kat/` — generated test vectors (gitignored; created by `scripts/gen_*.py`, run automatically by `make test`).
