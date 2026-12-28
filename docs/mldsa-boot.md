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

## Verification

```sh
make -j1 test-mldsa-boot SIM=verilator
make -j1 test-mldsa-boot SIM=icarus
make -j1 test-mldsa-recovery SIM=verilator
make -j1 test-mldsa-recovery SIM=icarus
make -j1 timing-mldsa-boot
make -j1 timing-mldsa-recovery
```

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
programmed. The dual-window configuration has no routing result yet.
