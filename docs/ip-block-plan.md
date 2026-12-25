# Quarc IP block plan (draft)

Goal: an open-source post-quantum crypto block that chip teams put in their SoC.
FPGA boards are the test platform, not the product.
The host asks for operations on key slots and never sees a private key.
A full secure element can be built around it later.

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

## Main design decision: who runs ML-KEM?

Today `fw/mlkem_sw.c` runs on the host CPU, so private keys pass through host
memory. That defeats the key-slot promise. The options:

| Option                             | For                                                              | Against                                                    |
| ---------------------------------- | ---------------------------------------------------------------- | ---------------------------------------------------------- |
| A. Private Ibex inside the block   | Reuses C code that passes KATs for all three operations; small RTL | ROM firmware becomes part of the trusted boundary          |
| B. Hardware controller (`mlkem.v`) | Fastest; no CPU in the boundary                                  | Only keygen exists; full design measured at ~150k LUT4     |

**Decided: B.** ML-KEM runs entirely in hardware, new and masked, in SystemVerilog.
The final chip has no CPU at all: a hardware command unit takes commands from the
host and starts operations on key slots. The Ibex SoC stays only as a test
platform until the hardware replaces it. The
150k LUT4 above come from an old unmasked design; the new one reuses our compact
Keccak and NTT and trades speed for area. The masked firmware that exists
(`fw/mlkem_sw.c`) is the reference the hardware is tested against.

## Structure

    host --APB--> command unit --> key enforcer --> ML-KEM controller (hardware FSM)
                                  |                 |
                              key slots         Keccak, NTT, noise sampler,
                                                range check, share RAM
    entropy port --> DRBG ------------------------> |

The enforcer is new RTL, in SystemVerilog. It checks slot state and policy
before the sequencer is allowed to start, and opens only the selected slot, only
for the duration of that operation.

Properties to prove formally:

1. No host-visible output is ever driven from key-slot memory.
2. An operation starts only if the slot is valid and its policy allows it.
3. `NO_OVERWRITE` holds until a full erase.
4. After completion, abort or reset, `done` is not raised until working memory
   is zeroized.

## CPU (test platform only)

The final chip has none, see above. This describes the current SoC.

Ibex is used unmodified, at a tested release, in a configuration lowRISC lists
as supported. Anything else loses the verification behind it.

- **Version:** v2.1.0 (`38c0709`), the one in OpenTitan's Earlgrey-PROD-M6
  production tapeout.
- **v1 configuration:** `maxperf-pmp-bmbalanced`, with 16 PMP regions. The PMP
  denies everything by default: `fw/pmp.h` programs and locks it before anything
  else runs. Code runs only from the ROM, data is never executable, and the CPU
  cannot reach the key store. `boot_pmp.S` tries to break this on the SoC.
- **Final chip candidate: `opentitan`.** Adds dual-core lockstep (two CPU copies
  that check each other), an ECC-protected scrambled instruction cache and
  data-independent timing. It is the closest to Tropic Square's TROPIC01, which
  also runs Ibex in lockstep. It is larger and needs icache RAMs, a scrambling
  key and alert handling. Decide before milestone 7.
- PMP limits what the CPU can access. Keys must also stay out of its reach: the
  key enforcer moves them on dedicated paths.

| Ibex v2.1.0 alone on ECP5 | LUT4   | Fmax     | ML-KEM firmware test at 25 MHz |
| ------------------------- | ------ | -------- | ------------------------------ |
| small                     | 6,217  | 35.5 MHz | 133 ms                         |
| maxperf-pmp-bmbalanced    | 12,898 | 25.4 MHz | 105 ms                         |

**Clock:** the FPGA only proves correctness, so it runs everything on one
15 MHz clock, made from the board's 25 MHz by a PLL (`rtl/clock_gen.sv`). `make
pnr` fails if the design is slower than that. The chip target is 50 MHz or more on one clock.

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
| 5 | Private Ibex sequencer, mailbox, zeroization                  | Host-level KATs pass; property 4 proven                               |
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
   The NTT needs no second multiplier: every ML-KEM operation on a secret is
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
   For the all-hardware version the first two masked blocks exist:
   `rtl/cbd_masked.sv` (noise sampler) and `rtl/range_masked.sv` (message
   decoding and ciphertext comparison). `make leakage-mlkem` checks them with a
   glitch-extended first-order test.
2. **Host bus:** APB only, or also TileLink-UL for OpenTitan-style SoCs?
3. **Shuttle and process:** depends on what is open when milestone 7 is done.
