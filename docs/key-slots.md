# ML-KEM key slots

Ibex has access to a command page at `0x1000_0400`. The reserved key range
at `0x0002_0000` remains unmapped and denied by locked PMP. The CPU cannot
change slot policy or read or write private key bytes through this page.

## SoC policy

The SystemVerilog engine in `rtl/kem_engine.sv` performs key generation,
encapsulation and decapsulation. The FPGA prototype reserves slot 0. Its
synthesis-time `GenerateMask` permits Ibex to request a new internally
generated key in each of slots 1–7 once per reset. No import, replacement or
CPU erase is enabled. Hardware fixes the flags to 0xe with unlimited uses.
This is a prototype policy. Compromised firmware could exhaust available slots
or request operations. A production controller still needs to authenticate
requesters and authorize each operation.

## Lifecycle

Ibex reads lifecycle status at `0x1000_0600`. Bits 1–0 encode Manufacturing
(0), Provisioned (1), Locked (2) and RMA (3). Bit 2 reports a pending
wipe and bit 3 reports an invalid state fault. Writes and unsupported
offsets raise bus faults even though PMP permits the surrounding crypto page.

| State | Generate | Encapsulate | Decapsulate |
| --- | --- | --- | --- |
| Manufacturing | Yes | No | No |
| Provisioned | Yes | Yes | Yes |
| Locked | No | Yes | Yes |
| RMA or fault | No | No | No |

The [policy store](policy-store.md) restores lifecycle before ROM measurement.
KEM and session access require a confirmed boot and matching live and stored
states. Publication suspends access until the new policy is active.

The enforcer checks lifecycle permission on each command in addition to
input lengths, slot flags, write-once policy and entropy health. Lifecycle
denials set the ordinary rejection status. In RMA or fault the whole KEM
page and CPU TRNG page return access faults. Session outputs are masked
immediately. A private reset starts the existing slot and scratch scrub.
The lifecycle controller waits for the enforcer to return to idle before
reporting RMA wipe completion. This acknowledgement covers the private
KEM path only. It does not erase CPU RAM or external storage.

`quarc_bus` accepts transitions on private inputs. Entry to Provisioned
requires authorization, a valid device root, an idle engine and at least
one committed slot. The FPGA top holds those trusted grants inactive.
The default board can generate volatile keys but cannot encapsulate,
decapsulate or advance lifecycle. The testbench models the future
provisioner. Never connect these inputs to CPU-writable registers.
Warm reset preserves lifecycle and erases slots. A locked device with
volatile slots therefore cannot recover usable keys after reset. FPGA
reconfiguration clears lifecycle. Persistent storage remains necessary.

## CPU interface

| Offset | Access | Meaning |
| --- | --- | --- |
| 0x00 | W | Bits 6–4 select a slot. Bits 3–0 request decapsulation (1), key generation (2) or encapsulation (5, slot field zero). All other bits must be zero. |
| 0x04 | R | Bits 0–4 are ready, done, rejected, limit reached and busy respectively. |
| 0x14 | R | Selected slot's limit in bits 31–16 and flags in bits 3–0. Invalid slots read zero. |
| 0x18 | R | Accepted decapsulations for the selected slot, including aborted ones. Invalid slots read zero. |
| 0x1c | W | Bit 0 enables completion interrupts. Bit 1 enables rejection and limit interrupts. |
| 0x20 | W | Next ciphertext word for decapsulation |
| 0x24 | R | Next generated public key word |
| 0x28 | W | Rewind both output streams and discard pending input lengths |
| 0x2c | R | Bits 0–5 indicate ciphertext input full, public key available, session valid, entropy failure, public key input full and ciphertext available |
| 0x30 | W | Next public key word for encapsulation |
| 0x34 | R | Next encapsulated ciphertext word |

Use aligned full-word writes. Wait for ready before issuing commands or
streaming data. The streams are little-endian. A public key occupies 296
words and a ciphertext occupies 272. Read an entire output before uploading
the next input because the memories are reused. The first upload write
invalidates the corresponding output. Writes beyond the input capacity are
ignored. Reads beyond the output length or during an operation return zero.

An accepted operation resets both upload lengths, invalidates the previous
session and clears sticky status. A rejected request sets an error. Read
status after every command, including after a failed attempt to use a slot.
For the full sequence see `fw/boot_mlkem.S`. It copies only public words.

## Hardware datapath

- A separate noise source and health monitor supply words over a private
  interface. Five words seed the mask generator. Key generation and
  encapsulation condition a further 48 words with SHAKE256 to obtain fresh
  seeds. No seed register is mapped to Ibex. Physical entropy qualification
  and independent evaluation of the conditioning construction are pending.
- A private masked Keccak sponge and two NTT cores work on separate shares.
  Coefficients in a supplied public key must be canonical. The engine aborts
  if any coefficient is greater than or equal to 3329.
- Decapsulation decrypts, derives the candidate key, re-encrypts and checks
  compression intervals in shares. It always computes the fallback key.
  The masked selection produces the session without a ciphertext-valid bit
  in MMIO. Both valid and malformed ciphertexts count as uses.
- The engine clears working registers, vector RAM, accumulators, NTT banks
  and the sponge before completion. Session shares are retained separately
  and gated by commit. They terminate on private wires in `rtl/bus.sv`.
  No channel consumer is connected yet. Reset or the next accepted
  cryptographic operation clears the old session.

## Private interface

Each bank stores 544 words per slot. The two simultaneous 32-bit words carry
one share each. The layout follows the logical fields in
`fw/mlkem_sw.c`, independent of compiler padding.

| Pair indices | Contents |
| --- | --- |
| 0–383 | Three polynomials, each with 256 16-bit coefficients per share |
| 384–391 | Two shares of the 32-byte fallback value |
| 392–543 | Public key hash and encapsulation key, striped across both banks |

The paired words total 4,352 bytes per slot. Policy and counts live separately.
Both banks are volatile. Reset invalidates all slots and starts a 4,352-cycle
scrub after release. Ready also requires the engine to acknowledge cleanup.
Reset cannot preserve keys, counters or locks across power cycles.

1. A trusted controller must authorize generation with `provision_ok` and
   supply `grant_slot`, `policy` and `use_limit` on the command edge. Only flags 0x6
   (decapsulation only, no export) and 0xe (also no overwrite) are accepted.
   Erase requires independent `erase_ok`. Both grants require a matching
   slot. The controller must assert the grant only for its intended transaction.
2. With `engine_ready` asserted, an accepted cryptographic command pulses
   `engine_start`. The engine samples `engine_keygen` and `engine_encaps` with that pulse.
   Encapsulation bypasses the slot data ports.
   Generation transfers input pairs on `pair_valid && pair_ready`.
   Decapsulation transfers output pairs on `key_valid && key_ready`. Hold
   each pair stable through backpressure.
3. Assert `engine_done` after the final transfer. An early completion or
   `engine_abort` cancels the operation. On `wipe_req`, clear private engine
   state and acknowledge with `engine_clean`. The enforcer trusts that signal.
   Failed generation scrubs the slot, including any previous unlocked key.
4. Only successful cleanup commits a generated key. A decapsulation is
   counted when it is accepted, before the first key word is read. Aborted
   attempts count too, so starting and aborting cannot give an attacker
   unlimited observations of a limited key. Zero limit means unlimited and
   the counter saturates at 65535. The engine must withhold usable results
   until commit. A missing acknowledgement stalls completion until reset.

## RTL cleanup guarantees

Run `make -j1 formal-crypto-cleanup formal-kue_policy` with the OSS CAD
Suite (including the Yosys Slang plugin). The proofs start under reset
and use induction with arbitrary RAM contents. They distinguish raw
`engine_done`, which requests cleanup, from KUE status bit 1, which
reports successful completion. The KUE waits for `engine_clean` before
committing a cryptographic operation. A rejected request can return a
denial without starting the engine.

| Proof | Checked behavior |
| --- | --- |
| [Engine scratch](../formal/kem_scrub.svh) | At the clean acknowledgement, every one of the 768 vector entries, 256 accumulators and eight entries in each seed, message, candidate, fallback, digest and matrix seed array reads zero. The controller also clears transfer, packing and comparison state. Auxiliary datapaths supply arbitrary responses in this proof. |
| [NTT and sponge](../formal/kem_memories.sv) | Each accepted NTT wipe clears both 256-row banks, their read registers, multiplication pipeline and arithmetic results before reporting completion. The sponge clears both shares of all 50 active 32-bit words and clears its parity, row and masked AND registers. An interrupted wipe starts over on reset. |
| [Engine sequencing](../formal/kem_cleanup.svh) | The actual controller starts both NTT wipes and the sponge wipe. The sponge acknowledges at scrub position 50. Both NTT cores pulse done at 257, recorded at 258. The engine enters clean only after position 767. Sampler, mask generator, comparison and selection registers are checked during scrub. |
| [Key banks](../formal/kue_scrub.svh) | Both 4,352-word banks clear on startup. Invalid slots read zero in idle, including after aborted generation or erase. No successful KUE completion occurs while either scrub or engine cleanup is pending. |

The memory proofs select an arbitrary fixed word and prove the cleared
prefix grows to include it. The controller proof checks the uninterrupted
sequences required by the individual memory proofs. A new reset restarts
cleanup. The clock must continue running. The KUE policy proof separately
checks write enables, validity and counter updates.

The scope is logical RTL state. Public key and ciphertext buffers, committed
valid slots and successful private session outputs intentionally survive
ordinary completion. These checks do not establish physical erasure,
resistance to faults, or absence of side-channel leakage.

## Synthesis and verification

The Manufacturing build with retained policy and ROM verification routed
at **26.02 MHz** against the **25 MHz** ULX3S clock constraint. The ECP5-85K build used 37,657
logic LUT4s, 11,156 flip-flops, 62 DP16KD blocks and 20 multipliers.
Including carry and RAM logic, placement used 46,045 of 83,640 TRELLIS_COMB
sites. These numbers exclude a future authenticated provisioning controller.

The run used the default banner ROM (`fw/boot.hex`, Clang 23.1.7), Yosys
0.72+34 and nextpnr-ecp5 0.11.1-218 with router1. The packing pipeline adds
two cycles per public coefficient during key generation and encapsulation.
Decapsulation keeps its separate masked comparison path. The timing report
covers the routed design. Board operation and physical leakage remain untested.

- `make test-kem-sponge` checks SHAKE output at a block boundary, including
  starting a new hash there and continuing the current stream.
- `make test-kem-private` checks the public key, ciphertext, private sessions,
  implicit rejection at both ends of a ciphertext, invalid public key,
  entropy failure and scrubbing against the repository reference and RTL
  invariants. Test entropy is supplied by the bench only.
- With the optional `kyber-py` package installed, run
  `python3 scripts/gen_mlkem_kat.py --check` to cross-check the deterministic
  private vectors against a separate implementation.
- `make test-mlkem-soc` runs the Ibex loopback with simulated ring noise.
  The bench supplies trusted transitions, checks Manufacturing and Locked
  denials, compares private sessions, verifies each public RAM write and
  inspects all 4,352 words of both key banks after RMA.
- `make test-kue` and `make formal-kue_policy` check slot policy and
  counter updates. The structural check covers private data paths within
  the enforcer. It does not prove the entire engine free of leakage.

Run simulations with `SIM=icarus` for four-state checks. The C reference
and legacy standalone controller are separate regression targets.

## Warm reset retention prototype

`rtl/crypto/quarc_retained_slot.sv` is a standalone FPGA experiment for
one ML-KEM key with the existing 544-pair layout. The default SoC and board profiles use the volatile enforcer. No CPU register or
external port exposes the retained shares.

A trusted controller supplies a one-cycle request when ready, an operation
grant, a 32-bit owner and the expected 32-bit epoch. The grant, owner and
epoch must remain valid through completion. The controller must authorize
each operation independently, impose a timeout using abort and discard
any partially restored key on failure. Only idle metadata is meaningful.
The prototype assumes a fixed unlimited-use decapsulation policy.

| Operation | Contract |
|---|---|
| 0 restore | Match owner and epoch. Transfer both shares together on each valid/ready handshake. Keep the destination private and invalid until done. |
| 1 store or rotate | Match the current epoch and any existing owner. Transfer 544 pairs to the inactive copy. Pulse publish only after staged and successful engine cleanup. |
| 2 retire | Match owner and epoch. Invalidate immediately and scrub both copies before accepting another command. |

Publication switches the active copy and advances the epoch on one
clock edge. A warm reset before that edge preserves the previous key.
A reset after publication preserves the new key. Retirement and wipe
advance the epoch for an occupied slot unless saturated. At saturation
the slot refuses further stores. A cold reset clears the epoch, so
handles must never cross a cold boot.

All resets are sampled on the rising edge. Hold cold reset low at
startup. Keep the clock running and release both resets for cleanup.
A warm reset restarts cleanup. For each copy the controller writes
544 zero pairs, issues 544 synchronous reads and checks the final
response on the next clock. An occupied slot verifies the inactive
copy in 1,089 cycles. An empty slot or a full wipe checks both in
2,178 cycles (87.12 µs at 25 MHz), excluding request acceptance.
Both shares must independently read zero.

A mismatch latches `storage_fault`, invalidates the slot and suppresses
ready, output data and wipe acknowledgement. The controller still
scrubs the other copy after a failure on the first. A warm reset or
another wipe cannot clear the fault. Cold reset clears it and requires
a new two-copy sweep before use.

Store and retire completion report the metadata change. Wait for ready
before reuse. Hold wipe high through wipe acknowledgement, which covers
both copies and takes priority over publication. Revocation gates the
stream immediately. It does not retire the committed key.

Run `make -j1 test-retained-slot` with `SIM=icarus` or `SIM=verilator`.
The bench checks both RAMs, interrupted replacement on either side of
publication, owner changes, stale epochs, stalls, revocation, retirement,
warm reset during wipe, first and last response errors, fault retention
and cold recovery. Standalone Yosys `synth_ecp5` used 6 DP16KD,
516 LUT4 and 123 flip-flops.
These counts exclude the existing enforcer and any integration logic.

The RAM loses state on power loss or reconfiguration. Durable storage
still needs authenticated protection of key material and policy, a
device-bound root, a rollback-resistant epoch and recovery tests on
the actual medium. Never route this private stream directly to flash.

## Retained slot integration with the key enforcer

The opt-in `rtl/crypto/quarc_retained_kue.sv` wrapper connects the
existing `kue` and the retained RAM to the private `kem_engine` interface.
The wrapper drives the enforcer command port internally. Only slot 1 is
addressable. Its policy is write-once with unlimited decapsulations.
The optional ULX3S retained profile connects this wrapper to the
service ROM and mailbox. The default images retain the volatile path.

The trusted caller presents a request when ready, holds the authenticated
owner, expected epoch and grant through completion, and supplies a bounded
watchdog abort. Use the new epoch after generation or retirement. A
request completes with a one-cycle done or error pulse. Wait for ready
before issuing another request. Reset or wipe cancels outstanding work.
Retirement takes effect at acceptance by the retained RAM. A later reset
or withdrawal of the grant cannot undo it.

| Operation | Integration behavior |
|---|---|
| 0 restore | Load the empty volatile slot from the retained copy. Keep the arithmetic engine in cleanup. Require the final pair, retained completion and engine cleanup before the enforcer marks the slot valid. |
| 1 generate | Require an empty retained and volatile slot. Each pair transfers to both destinations together. Publish on the enforcer commit after engine cleanup. |
| 2 retire | Check owner and epoch, invalidate the retained copy and reset the volatile enforcer and engine. Wait for ready for completed scrubbing. |
| 3 decapsulate | Require a restored or generated key with matching owner, epoch and grant. Stream both shares to the engine. |
| 4 encapsulate | Use the engine's public key input under a grant. No private slot is opened. |

Wire `engine_rst_no` to the engine reset. Revocation masks the key stream
immediately and resets volatile state, including the completed session,
on the next clock. A later restore needs a fresh grant. Hold wipe until
`wipe_done_o` confirms cleanup of both retained copies, the volatile
banks and the engine. The caller must enforce lifecycle permissions,
check exact ciphertext length before decapsulation and gate session
access on successful completion and live authorization. No host interface
or public key recovery service is provided by this wrapper.

Run `make -j1 test-retained-kue SIM=verilator` or use `SIM=icarus`.
The Verilator run completed in 642,691 clocks.
The bench uses the ML-KEM engine and `kat/kem_private.mem` to check the
generated public key and shared secret after warm reset and restore.
It exercises interrupted generation and restore, stale epochs, owner
changes, session revocation, retirement and wipe. Standalone ECP5
synthesis of the wrapper with both storage blocks and the enforcer
used 900 LUT4, 199 flip-flops, 22 DP16KD and one multiplier. The
arithmetic engine is outside that synthesis run. No board timing or
power-loss recovery claim follows from these checks.
