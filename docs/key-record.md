# Encrypted ML-KEM key records

The [record controller](../rtl/crypto/quarc_key_record.sv) implements
one fixed-size storage format for ML-KEM-768 slot 1. Its private stream
carries 544 pairs in the [key enforcer layout](key-slots.md#private-interface).
The [SPI F-RAM image](guides/ulx3s-crypto.md#encrypted-spi-f-ram-board-profile)
uses this controller with an FPGA-resident wrapping key and anchor. It has no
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

The original [record bench](../tb/tb_key_record.sv) models the trusted
service. The [OTP profile](#cold-recovery-with-a-private-otp-partition)
implements the service behind a private memory interface.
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
device root, protected anchor and media backend. The baseline ULX3S images exclude this controller.

## Private ML-KEM integration

The [persistent ML-KEM module](../rtl/crypto/quarc_persistent_kem.sv)
combines the [shared private controller](../rtl/crypto/quarc_persistent_kue.sv),
the record controller, the existing slot enforcer and the
ML-KEM-768 engine. This standalone FPGA experiment uses private slot 1.
Normal creation requires an empty durable slot. A separately authorized
rotation can replace a key for the same owner. Ownership transfer still
requires retirement. The retained ULX3S image still uses RAM.

The platform must supply a trusted clock, reset, owner, per-operation grant,
watchdog abort, entropy and the protected services above. Keep the same
owner and grant while using the loaded key. Pulse request on ready and
hold expected_epoch through done or error. Wait for ready again after a
result because cleanup can continue. For a new key, use the newly
published epoch before reading the public key. An interruption can
lose the result pulse. Recheck the protected metadata after reboot.

| Op | Private service behavior |
|---|---|
| 0 restore | Authenticate the complete record before transferring 544 pairs to the enforcer. Keep the arithmetic engine in cleanup. Commit the volatile slot only after the final transfer and cleanup acknowledgement. |
| 1 generate | Each engine pair goes to the enforcer and encryption controller together. Wait for readback, engine cleanup and enforcer commit before requesting publication. Withhold key use and public output until the anchor confirms the new epoch, bank and owner. |
| 2 retire | Evict the working copy and publish a tombstone. Failed publication can leave the old protected record active. Check the anchor before claiming durable retirement. |
| 3 decapsulate | Upload exactly 272 public ciphertext words on ct_valid and ct_ready before requesting the operation. Only a committed operation enables the two private session shares. |

The public key port covers word addresses 0 through 295 after generation.
Restore does not republish a public key. The caller must retain the public
key separately. Dropping the grant invalidates the volatile binding and
masks the session immediately. It does not retire the durable key. The
platform must authorize each restore and independently enforce permanent
lifecycle revocation. This module has no APB, host or provisioning port.

### Same-owner rotation

The persistent, OTP and managed private interfaces add a trusted
`rotate_i` input. Tie it low for the original behavior. The fixed-client
ULX3S profiles tie it low. A client cannot request rotation through the
public mailbox. Keep the existing per-operation grant and owner checks.

1. Quiesce clients, drop the working grant to evict the volatile key,
   then wait for cleanup and a fresh anchor. The volatile slot must
   be empty even when the durable record is occupied.
2. Present the current owner and published epoch. Hold `rotate_i` high
   with operation 1, the client grant and write permission through the
   result. Rotation cannot initialize a blank slot. The managed profile
   allows updates only in Provisioned with confirmed boot.
3. The normal generation path reserves a fresh ticket, encrypts into
   the inactive bank and verifies readback before publishing. The old
   epoch remains authoritative until the protected commit. Losing
   rotation authority aborts the operation and scrubs the candidate.
   A ticket already reserved stays consumed. If a physical commit
   could have started, recover the anchor before deciding the outcome.
4. After success, present the new epoch to read the public key. An
   old handle cannot access the replacement. Keep public-key delivery
   separate from the durable private record. A reset after publication
   can lose the public output before the client records it.

### Integrated verification

```sh
make -j1 test-persistent-kem SIM=verilator
make -j1 test-persistent-kem SIM=icarus
make -j1 timing-persistent-kem
```

The [testbench](../tb/tb_persistent_kem.sv) drives deterministic test
entropy and checks the public key and recovered shared secret against
`kat/kem_private.mem`. The test resets the controller and engine while
preserving the modeled media, root and protected metadata. Before
restore, the bench checks that
both volatile key banks and the authentication buffer have been scrubbed.
It checks wrong owners, stale epochs, a corrupted tag, a reset after
100 pairs, grant loss after the final pair, incomplete ciphertext, session
revocation, retirement and a power cut with a fully staged but unpublished
generation. The testbench recombines session shares only for comparison.

The rotation test withdraws authorization at the publication boundary.
Ticket 2 stays consumed while key 1 remains recoverable. Retirement
publishes a tombstone at epoch 3. The final power cut leaves the slot
empty and ticket 4 consumed.

### Integrated FPGA result, 28 December 2026

Before extraction of the shared private controller, the seed 1
out-of-context route on ECP5-85K, CABGA381 speed grade 6
used Yosys ABC9 and nextpnr router1. The combined module reached
40.53 MHz with +15.33 ns setup slack at 25 MHz. It used 31,746
TRELLIS_COMB, 7,603 TRELLIS_FF, 28 DP16KD and 13 multipliers. This
includes the ML-KEM engine, enforcer, AES-GCM record controller and
private buffers. It excludes Ibex, the service mailbox, entropy source,
trusted anchor and storage backend. No physical board was programmed.

After extracting the shared controller for the SPI F-RAM profile,
router1 stalled with ten connections left on seed 1. The module-only
timing target now uses seed 2. That route reached 41.94 MHz with
+16.15 ns setup slack at 25 MHz. It used 29,457 TRELLIS_COMB, 7,603
TRELLIS_FF, 28 DP16KD and 13 multipliers. The [full F-RAM board
image](guides/ulx3s-crypto.md#f-ram-profile-timing-on-28-december-2026)
uses seed 1 and has its own timing report.

## Cold recovery with a private OTP partition

The [OTP integration](../rtl/crypto/quarc_otp_kem.sv) connects the
private ML-KEM module to the SPI F-RAM controller and a separate
[OTP controller](../rtl/crypto/quarc_key_anchor.sv). The OTP controller
reconstructs the wrapping key, current owner, active bank, published
epoch and highest consumed ticket on every boot. No selector or
counter in F-RAM influences this decision.

This is a technology-independent IP target. It requires a private,
one-time programmable memory macro. The ULX3S F-RAM image still uses
volatile root and metadata registers. **Never route the OTP or factory
ports to FPGA pins, CPU registers or the untrusted SPI bus.** A physical
implementation must protect the macro, internal transfers, factory
source, debug access and test paths. No physical OTP was programmed.

### OTP map and scan

The partition uses 42 independently programmable 64-bit words. Its
address space is separate from the [firmware floor log](policy-counter.md).
Blank words read as zero. Each programmed word stores a 32-bit value
in the low half and its complement in the high half. Even a value of
zero uses 32 programmed bits. The encoding detects incomplete programming
under the assumed one-way bit model. It cannot authenticate a replaceable
memory device.

| Word address | Contents |
|---|---|
| 0–7 | Dedicated 256-bit wrapping key in eight words, most significant first |
| 8 | Provisioning seal `0x514b3031` |
| 9, 11, …, 39 | Reservation number 1 through 16 in order |
| 10, 12, …, 40 | Publication for the preceding reservation. Nonzero owner ID selects a live key. Zero publishes retirement. |
| 41 | Independent terminal revocation marker `0x52455631` (REV1), sensed first on every boot |

Hold reset low across a rising clock edge. An independent macro supplies
a registered quiet indication and a registered completion pulse with
stable read data. Accept one start pulse only while quiet. Programming
and verification are separate transfers. The OTP controller waits for
old transfers to drain before scanning. Report sensing and programming
errors through `otp_error_i`. A timeout, malformed entry or interrupted
nonblank word blocks access until reset and a successful rescan.
A damaged partition can require device retirement. Never silently skip
a malformed entry or restart the counter.

On a blank partition, trusted factory logic supplies a fresh device-specific
secret and holds `factory_i`, `program_i` and `access_i` high. The controller
scans all words for blankness, rejects all-zero and all-one keys, then
programs and verifies each key word. It programs the seal last. After
`factory_done_o`, clear the factory source, disable factory access and
reset for a fresh runtime scan. Hardware outside this IP must control
manufacturing authorization and secret generation. A blank runtime
partition never initializes itself.

On a runtime scan, only a contiguous prefix of reservation numbers is
valid. The corresponding publication words may be blank. A complete
publication toggles the selected bank, starting from empty bank A. An
unpublished reservation consumes its ticket without switching banks.
The controller never resumes an abandoned publication after reset.
A change of owner requires an intervening retirement. Epoch zero denotes
the initial empty state. Client owner zero is reserved.

### Capacity and failures

The partition allows **16 total attempts**, including retirements and
abandoned reservations. Creation, rotation and retirement each need a fresh
ticket. Reads and decapsulation consume none. At exhaustion a live key
can still be restored and used, but the log cannot record retirement.
The independent revocation word remains available. This small layout
is for evaluation. Size the log for expected field updates and failures
before production. Integrations with the earlier 41-word layout must
reserve a fresh word at address 41 and verify that the macro decodes
the full address range without aliasing.

### Permanent partition revocation

Use normal retirement to free a slot for reuse. Terminal revocation
permanently disables this entire wrapping-key partition, including
factory provisioning. It leaves the original bits in OTP and encrypted
records in F-RAM. The macro must keep raw reads private for the
device lifetime.

Only a trusted lifecycle controller should drive `revoke_i`. Hold
`access_i`, `program_i` and `revoke_i` high with `factory_i` low until
`revoked_o` confirms a verified marker. The request immediately masks
the root and service grant. The controller clears its working state,
drains outstanding OTP traffic, senses word 41 and programs it only
if blank. This works even with an exhausted log. A controller already
in a fault state requires reset before retry.

After any interruption, boot with client traffic blocked and check
the marker again. A complete marker asserts `revoked_o` and prevents
all further OTP accesses. A partially programmed marker raises
`storage_fault` and blocks the partition without acknowledging success.
If no bits were programmed, a reset can restore the old key. The
platform must retain pending revocation intent independently and
reassert it before allowing service. Keep the clock running for
volatile scrubbing even after `revoked_o` asserts. This signal confirms
the marker only.

The platform holds `access_i` throughout trusted operation and permits
writes separately with `program_i`. It must authenticate each caller,
enforce lifecycle and supply a watchdog abort. It must keep the clock
running and release client reset for scrubbing. A storage fault gates
access and resets the volatile binding while allowing cleanup to run.
After an uncertain publication, reset and recover the protected epoch
before deciding which operation completed. The private root is available
only inside the integration during authorized runtime.

### Tests

```sh
make -j1 test-key-anchor test-otp-kem SIM=verilator
make -j1 test-key-anchor test-otp-kem SIM=icarus
make -j1 timing-otp-kem
```

The [OTP bench](../tb/tb_key_anchor.sv) tests provisioning, interrupted
reservation and retirement, invalid log entries, unauthorized changes,
readback, exhaustion, revoked access and stalled transfers. It checks
terminal revocation on a full log with a live key, interrupted burns,
preemption of an in-flight reservation, repeated requests and factory lockout. The
[integrated bench](../tb/tb_otp_kem.sv) programs a synthetic key once,
zeros the factory input and resets the controller, processor-independent
ML-KEM datapath and SPI master. Only the modeled memories preserve the
record and its trust state. It checks all 296 public key words, rejects
a modified tag and checks the recovered eight-word shared secret against
`kat/kem_private.mem`. It holds a macro fault active while checking the
volatile scrub. It cuts power after replacement readback, restores the
old key at epoch 1, then rotates into the opposite bank at epoch 3.
After cold reset the old handle fails and the new record authenticates.
Retirement publishes epoch 4 with the ciphertext still present.
The bench finally revokes the partition and checks that
a cold boot with a pending client request cannot read the key.
These are digital model tests. Macro physics,
power sequencing, brownout behavior and physical leakage remain untested.

The rotation sequence passed in Verilator in 1,672,913 clocks. The
earlier sequence without rotation passed in both Verilator and Icarus
in 780,602 clocks. Before adding the private wipe port, an
out-of-context route of `quarc_otp_kem`
on ECP5-85K (CABGA381, speed grade 6, seed 1) met the 25 MHz target.

| Routed clock estimate | Slack at 25 MHz | COMB | FF | BRAM | Multipliers |
|---:|---:|---:|---:|---:|---:|
| 40.48 MHz | +15.30 ns | 32,742 | 8,129 | 28 | 13 |

This measures the private ML-KEM datapath, key enforcer, AES-GCM record
logic and both storage controllers. It excludes the processor, entropy
source, physical OTP array, external F-RAM and board I/O timing. The
target produces a timing report only.

## Managed lifecycle and durable revocation intent

The optional [managed profile](../rtl/crypto/quarc_managed_kem.sv)
wraps `quarc_otp_kem`. Connect `policy_valid_i` to the protected policy
store's ready signal, `policy_state_i` to its published state and
`lifecycle_i` to the managed lifecycle controller. Connect both fault
signals. The controller and store must agree before the profile opens
the OTP port. Hold `transition_i` during transition requests and quiesce
clients first. Access closes immediately during policy loading,
disagreement, fault or transition.

| Published state | Permitted operation | Additional requirements |
|---|---|---|
| Manufacturing | Provision a blank wrapping-key partition | Factory authorization, isolation and program permission |
| Provisioned | Restore, decapsulate, generate, rotate or retire | Confirmed boot, client grant and program permission for changes |
| Locked | Restore and decapsulate | Confirmed boot and client grant |
| RMA | Verify or permanently revoke the partition | Isolation and program permission |

Keep factory authorization low outside manufacturing. Capture verified
factory completion in the trusted supervisor before requesting a lifecycle
change. The transition itself suppresses the factory interface. The
supervisor still owns secret generation, authentication, idle checks,
authorization and recovery from interrupted provisioning.

A published RMA record is the durable instruction to revoke. An RMA
request, an invalid policy read (which also returns 3), a lifecycle fault
or a generic wipe request cannot independently authorize the burn.
After power loss the supervisor must restore the protected policy,
isolate clients and restore programming permission. The profile then
retries automatically, even without successful firmware boot. A verified
marker needs no further write.

### Coordinated lifecycle wipe

Connect lifecycle `wipe_req` to `wipe_req_i`. Keep isolation, programming
permission and the clock active through acknowledgement. The first
request cycle blocks client access and pulses private reset. The next
cycle releases that reset so the enforcer can overwrite both banks,
the engine can clear its scratch space and the authenticated record
controller can erase its plaintext buffer. The OTP path runs independently.
A client reset restarts cleanup. No fixed delay establishes completion.

Return `wipe_done_o` to lifecycle `wipe_done` once any other required
subsystems have also finished. The signal requires an active request,
published and authorized RMA, a verified revocation marker, no storage
fault and a fresh cleanup completion. A fault or generic wipe can
start cleanup without authorizing permanent revocation. A failed
marker read leaves the request pending. Keep the system isolated on
timeout. The lower-level `quarc_otp_kem` port `scrubbed_o` reports
private datapath cleanup during a held `wipe_i`. It waits for the SPI
controller to drain and become idle. It does not certify destruction
of the wrapping key, factory source or any external storage.

Hardware tracks completion of the overwrite sequences. The simulation
also fills and checks all 3,808 pairs of bank words, 272 plaintext
blocks, 768 vector entries and 256 accumulators. It exercises both
orders of OTP and cleanup completion, reset during cleanup, a generic
wipe from Locked and a torn revocation marker. Physical RAM readback
and remanence testing remain open.

The highest observed valid policy state survives client resets. A lower
published state or a controller fault latches `policy_error_o` until
power-on reset. Across cold starts the platform must protect both the
policy banks and the selector against rollback. The Locked-only firmware
floor counter cannot store lifecycle changes.

The [integration test](../tb/tb_managed_kem.sv) uses the actual managed
lifecycle, policy store and private ML-KEM RTL with modeled persistent
banks, selector and OTP. It cuts power after RMA publication just before
the programming edge, verifies retry and checks a second reboot for
duplicate writes. It also checks a corrupt selector, a stale factory
grant, a denied transition, Locked write denial, delayed lifecycle
restore, missing permissions and replay of an older valid bank on warm
reset. Both simulators passed. The separate lab image uses synthetic provisioning.

```sh
make -j1 test-managed-kem SIM=icarus
make -j1 test-managed-kem SIM=verilator
make -j1 timing-managed-kem
```

The managed wrapper routed out of context at 42.65 MHz (+16.56 ns
at 25 MHz) on ECP5-85K CABGA381 speed grade 6, seed 1. It used 30,502
COMB, 8,133 FF, 28 BRAM and 13 multipliers. This measurement excludes
the external lifecycle and policy controllers, physical memories and
I/O timing. The [ULX3S self-test](guides/ulx3s-crypto.md#managed-ml-kem-lifecycle-self-test)
adds the controllers and emulates OTP internally.
