# QMB1 signed boot profile

[quarc_mldsa_boot](../rtl/crypto/quarc_mldsa_boot.sv) is an optional
Crypto integration of the [ML-DSA-65 verifier](mldsa-verify.md),
[locked staging RAM](rot-image.md), [signing anchors](rot-anchors.md)
and [RoT execution gate](rot.md). Compile the
[file list](../rtl/crypto/quarc_mldsa_boot.f) from the repository root
with the ML-DSA roots table available. The minimum RoT file list stays
unchanged. This profile contains no CPU or external flash controller.
The existing SE and ULX3S boot images still use their original boot paths.

## Signed bytes

Sign the following 52-byte message using pure ML-DSA-65 with an empty
context. All integer fields use big-endian unsigned encoding. The
hardware constructs the message internally. No digest, verification
result or candidate signer ID enters from the loader.

| Byte offset | Size | Meaning |
|---:|---:|---|
| 0 | 4 | ASCII `QMB1` |
| 4 | 4 | Hardware `Target` parameter, default 1 |
| 8 | 4 | Locked source index 0, 1 or 2 |
| 12 | 4 | Security version sampled at start, nonzero |
| 16 | 4 | Number of locked 32-bit words |
| 20 | 32 | SHA-256 of those words, least significant byte of each word first |

Assign a distinct target for each incompatible execution layout and
policy domain. The integration fixes the RAM base and entry point. The
manifest has no unsigned entry point or load address. Supply whole words
only and sign any image padding. The default `AddrBits=12` window accepts
up to 16 KiB.

The [offline helper](../scripts/mldsa_boot.py) writes new files only.
The example uses a raw public key and an existing word-aligned image.

```sh
python3 scripts/mldsa_boot.py --image firmware.bin --target 1 --source 0 --version 5 manifest.bin
python3 scripts/mldsa_boot.py --public release.pub signer.bin
```

Sign `manifest.bin` offline. Feed exactly 1,952 raw public key bytes
followed by 3,309 signature bytes to the private authentication port.
The dedicated anchor format uses the first 32 bytes of ML-DSA's public
key hash, SHAKE256(pk, 32 bytes), with the first byte at bits 255–248.
The verifier captures these bytes from its own key hash and presents
them only with an accepted signature. Use this representation exclusively
for ML-DSA-65 in this partition. Primary and backup source masks have
one bit per source, with bit 0 for source 0. Both default to all three
sources. Configure narrower roles when provisioning the platform.

## Sequencing

1. Supply a protected Locked policy record, fresh sealed signing
   anchors and the trusted PMP lock indication. Use the same reset,
   sense and storage contracts as the RoT. Keep storage and anchor
   signals private. A trusted controller selects the actual boot source.
2. Pulse `load_i` with `load_grant_i`, `words_i` and `source_i`. Hold
   the grant and stream one word on each `valid_i && data_ready_o`
   edge. Mark only the last word with `last_i`. Once locked, the RAM
   ignores loader writes until reset or abort.
3. Pulse `start_i` with `start_ready_o`, a fresh increasing `attempt_i`
   and the candidate `version_i`. The private read port hashes the
   locked RAM. The RoT captures that digest, source and attempt.
4. Hold each authentication byte and `auth_last_i` stable until an
   `auth_valid_i && auth_ready_o` edge. Mark only the final byte.
   Bound loading, authentication and policy writes with a platform
   watchdog. A stalled producer can otherwise keep the transaction open.
5. The RoT checks the hardware verdict, source role, active signer and
   minimum version. Only `app_enable_o` permits application reads.
   Pulse `fetch_i` with a word offset. Use only `fetch_valid_o` responses.
   A fetch during measurement or verification cannot see private reads.
   The platform must gate every fetch path and prevent aliases or DMA
   writes to executable storage. Check `fault_o` even if `failure_o` is
   zero, since framing and anchor faults can originate outside the RoT.
6. Trial execution precedes permanent confirmation. Supply independent
   trusted health evidence under the [RoT contract](rot.md#integration-contract).
   Confirmation requires a recovery image that can boot at the new floor.
   Select one of the recovery configurations below at elaboration.
7. Assert reset or abort for at least one rising edge before another
   attempt. Flush outstanding transfers. Cold reset clears local history.
   Physical storage must retain revocations and prevent policy rollback.

## Recovery configurations

With the default `VerifyRecovery=0`, a trusted supervisor authenticates
recovery, checks its source role and binds the result to this attempt.
It supplies `recovery_ok_i`, `recovery_signer_i` and `recovery_version_i`
at commit. Hardware checks anchor eligibility and version. Tie
`recovery_load_i` and `recovery_protected_i` low in this mode.

With `VerifyRecovery=1`, the profile adds a second staging window of
the same depth. One SHA-256 engine and one ML-DSA verifier process both
images sequentially. Hardware ignores `recovery_ok_i` and
`recovery_signer_i`. The loader follows these additional rules.

1. Complete one load before beginning the other. On each `load_i` pulse,
   select candidate with `recovery_load_i=0` or recovery with
   `recovery_load_i=1`. Both windows must lock. Use distinct source IDs
   backed by independently bootable storage. Only the candidate window
   connects to the execution port.
2. Assert trusted `recovery_protected_i` before start and hold it through
   the running session. The platform must ensure the persistent recovery
   image and authentication bytes match the staged copy and remain
   available across resets. The RAM lock alone cannot ensure this.
   Loss of protection removes execution permission and faults the attempt.
3. Present both versions at start. Hardware measures recovery first,
   then candidate. Send two separate 5,261-byte authentication packets.
   On accepted bytes, `recovery_auth_o=1` identifies the recovery packet.
   Wait for ready again before sending the candidate packet.
4. Both signatures cover their own QMB1 fields under the same target,
   anchor revocations and source masks. The [recovery binding](rot-recovery.md)
   retains the authenticated version for this attempt, source and digest.
   A recovery failure prevents candidate authentication.
   `recovery_verified_o` indicates bound evidence only. A correctly
   signed older recovery can permit candidate trial, but confirmation
   fails with code 8 if recovery is below the candidate version.

The platform still selects and boots a fallback after a failed attempt.
This profile neither installs flash contents nor automatically redirects
execution to the second window.

## Signing-key retirement evidence

A protected supervisor can use the dual-window verifier to check whether
one provisioned key can cover both images after the other key retires.
Each successful, role-qualified verdict records the matching slot in
the pinned anchor pair. Both slots must match, both keys must still
be active, and the release must be confirmed at its exact version.
The verified recovery version must cover that version.

| Private output | Meaning when eligible |
|---|---|
| `pair_signer_o` | Common verified signer identifier, nonzero |
| `pair_attempt_o` | Attempt captured at boot start |
| `pair_recovery_version_o` | Version bound by the recovery verifier |
| `floor_o` | Existing policy output, equal to the confirmed release version |

The three pair outputs return zero in the single-window profile, before
confirmation, for mixed signers, after retirement or on loss of trust,
execution permission or recovery protection. Mixed signatures can still
authorize an ordinary boot. Keep these outputs private.

The [rotation fixture](../tb/tb_mldsa_rotation.sv) connects the verifier
to the [hardware maintenance supervisor](rot-storage.md#retirement-supervisor)
and shared storage controller. The supervisor compares the authorized
attempt and independently sensed floor, captures both anchors and the
verified recovery version, then requests isolation. It supplies the
surviving signer for both roles after the boot client resets.

The fixture uses the signed QMR1 verdict and write interlock. It models
the protected device inputs, media, policy sensing, isolation and
physical OTP responses. A platform must
keep the verified images protected through readback. The pair outputs
alone cannot authorize an irreversible write. This two-anchor scheme
permits one retirement. It cannot enroll another replacement.

## QMR1 retirement authorization

Enable both `VerifyRecovery` and `VerifyRetirement` for this optional
profile. The latter defaults off. After confirmation the boot verifier
can process **one** separate pure ML-DSA-65 proof with an empty context.
The [reference encoder](../scripts/mldsa_retire.py) and hardware assemble
the same 204 bytes. Integers are unsigned and big-endian.

| Offset | Signed field |
|---:|---|
| 0 | ASCII QMR1 |
| 4 | Target, boot attempt, media epoch and retirement mask, four 32-bit words |
| 20 | Device identifier, 16 bytes |
| 36 | Fresh challenge, 16 bytes |
| 52 | Sealed primary and backup identifiers, 32 bytes each |
| 116 | Release QMB1 bytes 8 through 51, including the measured digest |
| 160 | Recovery QMB1 bytes 8 through 51, including the measured digest |

Supply immutable nonzero device and authority identifiers. Pin the
authority independently of both boot anchors. Use the same signer ID
encoding as QMB1. The target mask retires the other anchor, 1 for
primary or 2 for backup. A trusted source must issue a fresh nonzero
challenge for every request, including after cold reset. Never let a
host choose or replay challenges. Keep the signed inputs stable through
the transaction. The platform must retire the challenge even on failure.

Freeze both slots and the selector before staging as specified by the
[interlock](rot-storage.md#retirement-supervisor). With `retire_ready_o`
high, pulse `retire_start_i` once. Stream the authority public key and
signature on the existing authentication port, with last on byte 5261.
The hardware supplies the message and reuses the boot verifier. Its
one-cycle `verified_retire_o` drives the interlock directly. The interlock
holds the grant across boot-client reset. A denied job cannot retry
before reset. A stalled stream grants nothing. Abort on a platform deadline.
A maintenance verdict never serves as a boot verdict.

The [public fixture](../tb/vectors/mldsa-retire.bin) contains the test
authority identifier, public key and signature. Generate an independent
fixture against the checked-in boot vectors with
`python3 scripts/mldsa_retire.py --fixture build/new-retire.bin`.
Only the simulation loads its expected authority from the fixture.
Production hardware must never accept that identifier from the caller.

## Verification

```sh
make -j1 test-mldsa-boot SIM=verilator
make -j1 test-mldsa-boot SIM=icarus
make -j1 test-mldsa-recovery SIM=verilator
make -j1 test-mldsa-recovery SIM=icarus
make -j1 test-mldsa-rotation SIM=verilator
make -j1 test-mldsa-rotation SIM=icarus
make -j1 build/mldsa-rotation.json
make -j1 timing-mldsa-boot
make -j1 timing-mldsa-recovery
```

The rotation test passed in Icarus and Verilator. It provisions the two
public identifiers in reverse fixture order, interrupts after the first write, resumes, seals and
checks that the factory path stays closed after cold reset. The backup
authenticates a version-5 release and independent version-7 recovery.
A valid QMR1 signature with a different challenge leaves the grant low.
The matching challenge authorizes retirement on a fresh attempt.
After primary retirement and cold reset, a version-6 release passes
signature and role checks but fails signer authorization. The retained
backup boots successfully. The mixed-key case in the recovery test
checks that confirmation produces no retirement evidence.

The [bench](../tb/tb_mldsa_boot.sv) models the protected banks and anchor
sense interface. It checks instruction fetches on synthetic images of
13 through 17 words across SHA-256 padding boundaries. The offline
[fixture](../tb/vectors/mldsa-boot.bin) contains only public material.
To generate an independent fixture with an ML-DSA capable OpenSSL,
run `python3 scripts/mldsa_boot.py --fixtures build/new-boot.bin`.
Keys and signatures vary per run. Each record contains the manifest,
image bytes, public key and signature after a common pair of signer IDs.

Both Icarus and Verilator passed 16 boot scenarios. The tests include
an unprovisioned signer with a valid signature, changed firmware, altered
signature, substituted version or source, wrong target, a source-role
denial, truncated authentication, abort, loss of a live lock and signer
retirement. A revoked recovery signer blocked confirmation without any
policy write. The accepted backup transaction raised the stored floor
from 5 to 6. A separate cold session retained the policy storage, restored
the original test anchor pair and rejected the valid version 5 image.
The test checks the first instruction word and an out-of-range fetch.
It does not execute the synthetic firmware on a CPU.

Both simulators passed all 10 [dual-image cases](../tb/tb_mldsa_recovery.sv).
The bench covers identical
sources, changed recovery data or signature, a forbidden source role,
truncation, revocation, a bad candidate and loss of storage protection.
It checks that version 6 recovery cannot commit version 8 and that
version 8 recovery can cover version 6 with external approval held low.

## FPGA estimate

The earlier single-window 16 KiB configuration met 25 MHz in an out-of-context ECP5-85K
CABGA381 speed grade 6 route with seed 2 and router1.

| Routed estimate | Slack at 25 MHz | COMB | FF | BRAM | Multipliers |
|---:|---:|---:|---:|---:|---:|
| 36.77 MHz | +12.80 ns | 18,983 | 7,179 | 16 | 4 |

This includes staging RAM, SHA-256, the ML-DSA verifier, anchor reader
and RoT policy logic. It excludes the processor, physical anchor and
policy media, flash controller and board I/O timing. No hardware was
programmed.

On 29 December 2026 the dual-window configuration with QMR1 enabled
passed ECP5 synthesis and structural checks. Yosys reported 19,667 LUT4s,
7,748 flip-flops, 24 DP16KD blocks and four MULT18X18D multipliers for
`quarc_mldsa_boot`. This includes the shared verifier and two 16 KiB
windows. The external interlock, maintenance supervisor and storage
controller are separate. Routed timing remains unmeasured.
