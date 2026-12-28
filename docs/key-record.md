# Encrypted ML-KEM key records

The [record controller](../rtl/crypto/quarc_key_record.sv) implements
one fixed-size storage format for ML-KEM-768 slot 1. Its private stream
carries 544 pairs in the [key enforcer layout](key-slots.md#private-interface).
The prototype runs independently of the retained ULX3S image. It has no
CPU interface. Never connect its private ports to SPI, APB or external RAM.

## Decision and trust boundary

Keep bulk ciphertext in two independently rewritable banks. Keep the
device key, ownership and publication state inside a protected service.
The seven-word RoT policy medium cannot hold a key record. Reuse its
inactive-bank and readback approach, with an independent counter for
encryption attempts. The active epoch alone cannot allocate nonces.
An interruption after the first ciphertext write would otherwise allow
the next attempt to reuse the same IV.

Three interfaces have different responsibilities.

| Interface | Required behavior |
|---|---|
| Trusted client | Authenticate the owner and authorize each operation against lifecycle and slot policy. Supply the expected epoch of the handle. Hold grant, owner and expected epoch through the result. Consume data only on valid/ready handshakes. |
| Protected service | Provide an exclusive, stable, device-specific 256-bit wrapping key dedicated to this format and slot, plus an atomic rollback-resistant metadata record. Fence previous requests before asserting validity after reset. |
| Media | Store 273 blocks of 128 bits per bank, 4,368 bytes each. Only this port carries externally storable data. Completion of a write means durable programming. |

The trusted service is modeled in [the bench](../tb/tb_key_record.sv).
Its metadata contains a 64-bit high-water mark, 64-bit published epoch,
32-bit owner, bank selector and occupied bit. Factory initialization sets
all fields to zero under a new key. Never initialize on a read error or
roll the high-water mark back while keeping the key. A platform must
bind the root and counter to the same provisioning and recovery domain.
Physical provisioning, root derivation, counter endurance and an actual
durable medium remain open.

## Record format QK01

The [AES-256 encryption core](../rtl/crypto/quarc_aes256.sv) follows
[FIPS 197](https://csrc.nist.gov/pubs/fips/197/final). The record controller
uses [GCM](https://csrc.nist.gov/pubs/sp/800/38/d/final) with a 96-bit IV,
one 128-bit block of associated data and a full 128-bit tag. All fields
are most significant byte first. This fixed format does not implement a
general-purpose packet encryption interface.

| Field | Encoding |
|---|---|
| IV | ASCII `QK01` followed by the reserved 64-bit ticket, which becomes the published epoch on success |
| Associated data | ASCII `QK01`, 32-bit owner, bytes `01 01 0e 00` and 32-bit bank number |
| Policy bytes | Slot 1, ML-KEM-768 type 1, flags `0xe`, unlimited use code 0 |
| Blocks 0–271 | Ciphertext of two consecutive pairs per block. Each pair is share 1 followed by share 0, each 32 bits. |
| Block 272 | Authentication tag |

The restore path buffers the entire decrypted record in private RAM.
Only an exact tag match enables the output stream. A failed check
returns an error and starts cleanup. The implementation is unmasked.
It has no physical leakage or fault-injection qualification.

## Transaction rules

Pulse `request` when `ready` is high. The opcodes are 0 for restore,
1 for creation or replacement, and 2 for retirement. An occupied record
requires a matching owner even for replacement or retirement. A trusted
caller must separately authorize replacement of a write-once volatile
slot. No automatic fallback to an older bank is allowed.

1. For each change, reserve `high_water + 1` through `reserve_req`.
   The service atomically advances only the high-water mark. Exhaustion
   refuses further changes. Provision an independent terminal root wipe.
2. For creation or replacement, stream the private pairs. The controller
   encrypts the inactive copy and reads back every block, including its
   tag. Retirement skips the data transfer.
3. At `staged`, wait for the caller's separate `publish` decision.
   The service accepts `commit_req` only against the reserved ticket and
   unchanged prior record. A single atomic update switches the bank,
   epoch, occupancy and owner. Retirement publishes an empty record with
   a zero owner. The controller checks the updated metadata before done.
4. To restore, read only the published bank with the published epoch.
   Keep the destination invalid until all pairs transfer and done pulses.
   Discard a partial destination on any error, revocation or reset.

Registered `anchor_ack` and `media_done` acknowledge exactly one held
request at a rising edge. The new protected state must be visible the
following cycle. Media responses may be adjacent. Keep `media_idle` low
until stale transfers have drained. A controller reset cannot cancel a
durable change already in flight. Recover the authoritative anchor before
reissuing any operation. After an ambiguous completion, inspect that
anchor even if the caller never observed done.

| Interruption | Recovery |
|---|---|
| Before reservation | Previous anchor remains authoritative. No new ciphertext can have been written. |
| After reservation, before commit | The old record remains active. The consumed ticket cannot be reused. |
| During atomic publication | The protected backend must recover exactly the old or new record. |
| After commit, before done | The new epoch is authoritative, including a retirement tombstone. |
| Corrupt active record | Reject the restore without releasing a pair. Authorized recovery or reprovisioning is required. |

The default 20-bit timeout counts stalled handshakes. Keep the clock
running after reset or abort. Cleanup overwrites 272 quarantine words
and waits for the media interface to drain. Retirement revokes logical
access. Old ciphertext may remain on the medium. Compromise or rollback
of the trusted service is outside the simulated guarantees.

## Reproduction

```sh
python3 scripts/key_record_vector.py --check
make -j1 test-key-record SIM=verilator
make -j1 test-key-record SIM=icarus
make -j1 timing-key-record
```

The Python check uses `cryptography` AESGCM to reproduce the checked-in
synthetic record. The HDL tests compare every block and tag, interrupt
writes and publication, recover after controller resets, replay an old
record into the same bank and check owner, root, ciphertext and tag
mismatches. They also cover cancellation after reservation, stalled
media, readback mismatch, grant withdrawal, cleanup, retirement and
counter exhaustion. Both simulators passed. A controller reset with
retained test memories models a power interruption. It cannot establish
the analog behavior of an actual storage device.

### Standalone FPGA result, 28 December 2026

The controller routed out of context on ECP5-85K, CABGA381 speed grade 6
using Yosys ABC9 and nextpnr router1, seed 1. The clock target was
25 MHz. The reported maximum was 68.58 MHz with +25.42 ns setup slack.
Utilization was 8,055 TRELLIS_COMB, 2,333 TRELLIS_FF, four DP16KD and
zero multipliers. This measurement excludes the key enforcer, processor,
device root, protected anchor and media backend. The existing ULX3S
bitstreams do not include this controller.
