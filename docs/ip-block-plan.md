# Quarc Crypto accelerator component plan (draft)

The full [Quarc Crypto profile](ip-family.md#quarc-crypto--cryptographic-subsystem)
includes [Quarc RoT](rot.md). This document specifies a separately buildable
ML-KEM accelerator component within Crypto. Its v1 exclusions apply to the
component only. A complete Crypto integration must provide the inherited
RoT services and gate key operations on the resulting policy.

FPGA boards are the test platform. The host requests operations on key
slots and never receives a private key. The standalone [Quarc SE](roadmap.md)
adds device services and physical integration.

## Scope of v1

| In                                             | Out (integrator or later)             |
| ---------------------------------------------- | ------------------------------------- |
| ML-KEM-768 keygen, encaps, decaps              | ML-DSA-65 (v2)                        |
| Key slots with usage policy enforced in RTL    | Non-volatile key storage, OTP         |
| Entropy **input** port with health/valid flags | Physical entropy source of the chip   |
| Constant-time operation, zeroization, masking  | Fault protection (v2)                 |
| CPU memory protection (PMP), locked at boot    | Dual-core lockstep (see CPU below)    |
| APB host port, one interrupt                   | SPI, Noise channel, secure boot, UART |

v1 must not be described as resistant to power analysis until the masked design
has been evaluated, nor as resistant to fault attacks.

## Ibex and the ML-KEM engine

**Keep Ibex in the chip.** Its boot ROM locks memory protection. Firmware
handles host commands, sequencing, and errors. It requests cryptographic
operations by slot number. Hardware independently enforces slot permissions
and runs the secret-bearing steps of ML-KEM.

The [private ML-KEM engine](key-slots.md) connects to the hardware
slot enforcer. The CPU exchanges public data through a command page.
The C implementation (`fw/mlkem_sw.c`) is a separate regression image.
The SoC build uses SystemVerilog sources with generated Verilog for tools
that require it. Legacy handwritten Verilog stays outside the SoC build.

## Host interface progress

The [APB4 mailbox](crypto-mailbox.md) connects to a private Ibex ROM
service in the optional `QUARC_CRYPTO` build. Hardware binds the submitted
command to its claim and platform slot grant. The existing enforcer gates
key access and supplies the commit event before firmware can publish output.
The APB regression includes reference vectors and timeout recovery. The
watchdog restarts the private SoC and isolates APB until the trusted grant
ends. The [cleanup proofs](key-slots.md#rtl-cleanup-guarantees) cover private
working memory, both key banks and the order of acknowledgements. The
[integrated ECP5 route](crypto-mailbox.md#integrated-ecp5-timing) reached
25.41 MHz on seed 1 with the service ROM and a 25 MHz constraint.

## Target structure

    host --APB--> mailbox <--> Ibex + locked PMP + ROM + data RAM
                                  |
                            command / status
                                  |
                             key enforcer ----> masked ML-KEM controller
                                  |                  |
                             private slots      Keccak, NTT, sampler,
                                                range check, private RAM
    entropy port --> DRBG --------------------------> |

The enforcer is new RTL, in SystemVerilog. It checks slot state and policy
before the engine is allowed to start, and opens only the selected slot, only
for the duration of that operation.

Properties to prove formally:

1. No host-visible output is ever driven from key-slot memory.
2. Decapsulation starts only if the slot is valid and its policy allows it.
3. `NO_OVERWRITE` holds until a full erase.
4. After completion, abort or reset, KUE success remains low until private
   working memory is zeroized. The engine's internal `done` starts cleanup.

## CPU and memory protection

See the [security comparison](security-comparison.md) for the chip target.

Ibex is used unmodified, at a tested release, in a configuration lowRISC lists
as supported. Anything else loses the verification behind it.

- **Version:** v2.1.0 (`38c0709`), the one in OpenTitan's Earlgrey-PROD-M6
  production tapeout.
- **v1 configuration:** `maxperf-pmp-bmbalanced`, with 16 PMP regions. The PMP
  denies everything by default: `fw/pmp.h` programs and locks it before anything
  else runs. Code runs only from the ROM, data is never executable, and the CPU
  cannot reach the key store. `boot_pmp.S` tries to break this on the SoC.
- **Chip hardening target: `opentitan`.** Adds dual-core lockstep (two CPU copies
  that check each other), an ECC-protected scrambled instruction cache and
  data-independent timing. It is the closest to Tropic Square's TROPIC01, which
  also runs Ibex in lockstep. It is larger and needs icache RAMs, a scrambling
  key and alert handling. Validate before milestone 7.
- PMP limits what the CPU can access. Keys must also stay out of its reach: the
  key enforcer moves them on dedicated paths.

| Ibex v2.1.0 alone on ECP5 | LUT4   | Fmax     | ML-KEM firmware test at 25 MHz |
| ------------------------- | ------ | -------- | ------------------------------ |
| small                     | 6,217  | 35.5 MHz | 133 ms                         |
| maxperf-pmp-bmbalanced    | 12,898 | 25.4 MHz | 105 ms                         |

The ULX3S runs on its 25 MHz oscillator. The SoC clock, UART divisor,
timer and testbenches use that frequency. `make pnr` enforces 25 MHz for
the routed design. The chip target remains at least 50 MHz.

The data port registers a request after Ibex checks PMP. Ibex holds the
request until the selected device accepts it. This adds one clock per
transaction and keeps the address adder and PMP checks out of the return
path for grants. `make formal-request` checks the register under arbitrary
bus stalls, assuming the CPU holds ungranted requests and the bus only
grants active requests.

## Licensing

Target: Apache-2.0 for everything we write, RTL included. It is what Ibex and
OpenTitan use, so code can move both ways, and one licence is simpler than two.

- Today RTL is CERN-OHL-P-2.0, also permissive. Changing it needs the agreement
  of everyone holding copyright in it. By git history that is Drasko Draskovic
  and b1ackd0t (or their employer), who wrote most of the RTL.
- Then: one `LICENSE`, an SPDX header in every file, and a licence check in CI.
- Dependencies in the RTL or the chip flow: Apache-2.0, BSD, MIT, ISC or
  Solderpad only.

| Part                     | Licence      | Use                                  |
| ------------------------ | ------------ | ------------------------------------ |
| Ibex                     | Apache-2.0   | Private sequencer                    |
| OpenTitan (KMAC, entropy)| Apache-2.0   | Candidates for masked Keccak, DRBG   |
| LibreLane / OpenROAD     | Apache-2.0 / BSD-3-Clause | RTL-to-GDS flow         |
| SKY130, IHP SG13G2 PDKs  | Apache-2.0   | Open processes                       |

Icarus is GPL, but it is a tool we run; nothing of it ships in the block.

## Area baseline

Yosys synthesis to SKY130 HD (tt, 25C, 1.8 V). Cell area only: no memories,
placement, clock tree or timing constraint. kGE = area / 3.7536 um2 (NAND2).

| Block                         | Area (um2) | kGE | Note                                     |
| ----------------------------- | ---------- | --- | ---------------------------------------- |
| Keccak core                   | 116,319    | 31  |                                          |
| Keccak engine, before         | 385,511    | 103 | Five spare copies of the 1600-bit state  |
| Keccak engine, now            | 151,421    | 40  | Copies removed                           |
| SHA-3 wrapper                 | 92,783     | 25  | Plus 6 kbit buffers at default size      |
| DRBG                          | 78,889     | 21  | Plus 832-bit output buffer               |
| NTT                           | 28,635     | 8   | Plus 2x 256x12 SRAM and a 128x12 ROM     |

Next savings: SHA-3 and DRBG each hold their own 1600-bit sponge state as well.

## Milestones

| # | Work                                                          | Exit criterion                                                        |
| - | ------------------------------------------------------------- | --------------------------------------------------------------------- |
| 1 | Redesign NTT: synchronous-read SRAM, pipelined multiply/reduce | Same KATs pass; synthesizes to SKY130; basemul passes on BeagleV-Fire |
| 2 | One reset strategy; synchronous reads everywhere; FPGA code isolated | No register relies on an initial value; lint rule in CI          |
| 3 | Freeze host interface, slot format and threat model           | Reviewed; masking decided (see below)                                 |
| 4 | Key enforcer + key slots in SystemVerilog                     | Rejection tests pass; properties 1-3 proven, in CI                    |
| 5 | Ibex mailbox, hardware ML-KEM and zeroization                  | Host-level KATs pass; property 4 proven                               |
| 6 | ACVP vectors; constant-time check of the real GCC build       | All ML-KEM-768 groups pass; no secret-dependent branch or divide      |
| 7 | Full RTL-to-GDS on IHP SG13G2 or SKY130                       | Clean DRC/LVS, timing met, gate-level simulation passes KATs          |
| 8 | Test chip on an open shuttle                                  | KATs pass on silicon                                                  |

Milestone 1 status: RTL done, on-board check open.

| NTT on ECP5 (yosys, nextpnr)     | Old Verilog           | SystemVerilog   |
| -------------------------------- | --------------------- | --------------- |
| LUT4 / 18x18 multipliers         | 2,318 / 22            | 970 / 4         |
| Memory                           | distributed, async read | 2 block RAMs  |
| Cycles forward / inverse / basemul | 3,587 / 4,355 / 900 | 938 / 938 / 647 |
| Fmax                             | 16.5 MHz              | 65.6 MHz        |

## Toolchain rule

Every module must work with the open-source flow. SystemVerilog is read directly
by Verilator, and through `sv2v` by Icarus, Yosys, nextpnr and SymbiYosys. CI
runs lint, both simulators, firmware on the simulated SoC, and the proofs.
Style: lowRISC, without interfaces (Icarus rejects them).

## Open questions

1. **Masking (decided: in v1).** Keccak gets our own compact masked core, which
   trades speed for area. OpenTitan's KMAC gives correct hashes on a
   request/grant bus but is too large: 52,880 LUT4 masked on ECP5, or 28,724 for
   its SHA-3 core without the randomness generator, against 7,721 for our
   unmasked SHA-3. It stays a reference to test against. Ours
   (`rtl/sha3_masked.sv`, with the Keccak core, padding and a Trivium mask
   generator) takes 5,244 LUT4 and is used in the SoC. The core passes a
   simulated first-order leakage test, which does not model glitches. The ML-KEM
   firmware test takes 126 ms with it instead of 105 ms at 25 MHz.
   Firmware seeds the mask generator from the TRNG (`trng.sv`), which samples
   eight ring oscillators on the FPGA and runs the SP 800-90B health tests. How
   much entropy the rings give has not been measured on a board yet.
   The firmware reference uses one NTT core. Every ML-KEM operation on a secret is
   linear, so the engine processes two random shares mod q one after the other.
   A wipe command (256 cycles) clears its memory and data registers in between.
   `make leakage-ntt` passes the same kind of first-order test, with the same
   limits.
   The firmware keeps the key, the message, the noise and the outcome of the
   ciphertext check in two shares from start to finish (`fw/masked.h`). One
   gadget, a masked range check, does both message decoding and ciphertext
   comparison. `make test-leakage-fw` runs each step that handles both shares on
   the simulated SoC and tests the CPU's registers, operand paths, data bus and
   RAM; it found leaks the compiler had added, now fixed. Still open: glitches,
   second-order attacks, measurements on a board, and the plain copies between
   the tested steps.
   The private ML-KEM engine uses parallel NTT cores, one per share.
   `rtl/cbd_masked.sv` samples noise and converts message bits.
   `rtl/range_masked.sv` decodes the message and compares ciphertexts.
   `make leakage-mlkem` checks those two blocks with a glitch-extended
   first-order test. The complete engine still needs its own assessment.
2. **Host bus:** APB4 is the first binding. A TileLink-UL adapter remains open.
3. **Shuttle and process:** depends on what is open when milestone 7 is done.
