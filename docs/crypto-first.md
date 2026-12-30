# Delivery order for RoT, Crypto, software and SE

**Transition, 30 December 2026.** [Crypto v0.1](crypto-baseline.md)
is the board-independent evaluation baseline for SE integration.
Continue firmware and host development with SE. Keep independent protocol
review, real storage, entropy and hardware qualification open.

**Decision, 29 December 2026.** Complete the work that can be verified
without a board in dependency order. Start with the shared RoT, then
Crypto, then firmware and host software. Keep tests and reference peers
with the RTL they verify. Track each physical test separately so a
missing board never blocks an independent engineering task.

The 28 December product decision still applies. Qualify Crypto on FPGA
and then as reusable ASIC IP. Integrate the standalone SE on FPGA before
full-chip ASIC implementation. SE remains the intended chip. A separate
Crypto tapeout is outside the plan. Keep shared RTL in SystemVerilog,
use 25 MHz and single-worker builds as the baseline, and isolate board
and technology bindings from portable IP.

## Work without a board

### 1. RoT — portable evaluation baseline

The [draft.2 handoff](rot-package.md#board-independent-baseline-and-hardware-handoff)
records the board-independent baseline. Preserve this interface while
developing Crypto. Keep correctness fixes in scope. Track the host PMP
signal, processor-level confirmation proof and physical qualification
separately. The optional [signed retirement profile](mldsa-boot.md#qmr1-retirement-authorization)
uses the Crypto verifier alongside the generic RoT package.

1. **Protected storage.** Verify the [OTP adapter](policy-counter.md#runtime-macro-adapter),
   monotonic counter, private NVM interface and retained media models.
   Include blank checks, lost acknowledgements, torn writes, timeouts,
   denied programming, stale replies and replay of previously valid media.
2. **Integrated boot.** Connect the protected floor to signed A/B boot,
   trial health, confirmation and independent recovery. Sweep resets
   between every durable change. Require a matching authorized image,
   fail closed on inconsistent state and never restore a lower floor.
3. **Ownership and retirement.** Exercise factory lockout, anchor
   provisioning, rotation, revocation and RMA across cold resets.
   Verify debug gating, wipe acknowledgements and access isolation.
   Keep the host protection contract CPU-independent. Validate it on
   the Ibex reference host through observable interfaces.
4. **Exit evidence.** Run the isolated package tests and formal suite,
   integration regressions, lint and synthesis. Publish reproducible
   inputs, fault coverage, port contracts, remaining assumptions and
   the physical test procedure. Track open items in the [roadmap](roadmap.md).

### 2. Crypto — evaluation baseline

1. Exercise TRNG health checks, conditioning, HMAC_DRBG instantiation,
   reseeding and failure isolation with deterministic sources, published
   vectors and injected failures. Record the [assumed entropy budget](crypto-random.md#engineering-budget-for-the-25-mhz-configuration).
2. Integrate durable encrypted key records with trusted authorization,
   modeled roots, rotation, revocation and interrupted-write recovery.
3. Implement private session handles and derivation, general AES-256-GCM
   packet processing and X25519. Check independent reference vectors,
   nonce handling, invalid peers, stale handles and erasure.
4. Specify and review the authenticated hybrid protocol before integration.
   Bind the transcript and peer identity to ML-KEM and X25519, derive
   independent directional keys and test replay, abort and teardown with
   a separate peer. Run the combined regressions and package checks.

### 3. Software — active with SE

1. Finish boot, update and recovery firmware, provisioning tools and
   signed image tooling against simulated storage and the RoT contract.
2. Complete the embedded driver and external host SDK against a versioned
   transport model. Test framing, deadlines, cancellation, ownership
   transfer, error mapping and session teardown. Keep private keys in RTL.
3. Ship runnable examples, negative tests, compatibility fixtures and
   reproducible builds. Exercise the host client against the simulated
   device, including interrupted updates, retries and incompatible versions.

### Evidence that still requires hardware

Keep measured OTP programming, power loss, retention and endurance,
physical entropy qualification, real I/O and timing, leakage, fault
injection and tamper response open until measured on the relevant
hardware. Macro selection and electrical signoff also need the selected
technology's models and constraints. Preserve exact bitstream, firmware,
vector and board identifiers with each measurement.

## Required capabilities and ownership

These are open requirements for the complete profiles. Passing the driver
tests establishes a functional baseline only. Crypto owns reusable services.
SE owns the device lifecycle and external product interfaces. Test shared
dependencies in Crypto before committing its ASIC interface.

| Crypto FPGA requirement | Current evidence and remaining work |
| --- | --- |
| Physical FPGA validation | The [ULX3S HMAC_DRBG loopback](guides/ulx3s-crypto.md) routed at 28.89 MHz and the retained profile at 28.57 MHz against 25 MHz. Both passed simulation. Run on hardware and record the results, including failure paths. |
| TRNG and conditioning | Raw noise collection, health tests and KEM-specific SHAKE256 conditioning exist. Measure the source and review the conditioner. |
| DRBG | The [private HMAC_DRBG evaluation path](crypto-random.md) is integrated behind a build option. Qualify the source, seed budget and hardware implementation before enabling it by default. |
| Persistent protected keys | [Encrypted records](key-record.md) use an SPI F-RAM backend in the lab profile. The OTP model covers [same-owner rotation](key-record.md#same-owner-rotation), interrupted publication, cold recovery and revocation. Bind and qualify the physical OTP macro. |
| ML-DSA-65 verification | [Standalone RTL](mldsa-verify.md) passes the pure external ACVP group. The [QMB1 boot profile](mldsa-boot.md) checks signatures over measured firmware before trial execution. Dual-window RTL authenticates recovery before the candidate. Physical storage and board validation remain open. |
| ML-DSA-65 signing and key generation | The [standalone signer](mldsa-sign.md) encloses [key generation](mldsa-keygen.md) and a volatile slot. The [managed service](managed-sign.md) adds private randomness, owner checks and verification before release. Sharing SHAKE reduces ECP5 packed logic by 32.5%. The standalone [routed service](managed-sign.md#routed-result) met 25 MHz with +4.74 ns slack. The [combined Crypto simulation](managed-sign.md#crypto-soc-integration) passed signing, OpenSSL verification and RMA during message intake. The [compact build](managed-sign.md#combined-fpga-capacity) packs at 95.1% logic use. The [lane-serial option](managed-sign.md#lane-serial-shake-experiment) uses 90.3% with an estimated 15.97 MHz before routing. The [shared TOR registered-fetch profile](managed-sign.md#combined-routed-timing) routed at 25.09 MHz with 78.3% logic use out of context. The [authenticated SoC option](managed-sign.md#authenticated-crypto-soc) checks a signed one-shot request and rejects replay within a boot. It requires protected configuration and a fresh platform nonce. It [routed at 27.09 MHz](managed-sign.md#masked-pmp-comparison) out of context with +3.08 ns slack at 25 MHz. The [fixed-client image](guides/ulx3s-crypto.md#signing-image-timing) routed at 27.81 MHz and the [authenticated ULX3S image](guides/ulx3s-crypto.md#authenticated-image-results) at 26.31 MHz. Physical testing remains open. |
| AES-256-GCM | [Packet RTL](gcm.md) supports authenticated encryption, verified decryption and transmit IV allocation. The [session wrapper](session-packets.md) binds directional keys and rejects replay. |
| X25519 | [Private RTL](x25519.md) covers public key generation, agreement and all-zero rejection with RFC vectors. The [peer proof](handshake.md) reuses the captured ephemeral scalar for agreement and transfers the result directly to private derivation. |
| Secure session services | The [private slot](session.md) derives two traffic keys and enforces revocable handles. Packet tests cover teardown and replay. The [channel experiment](channel.md) binds both KEM streams, signs the transcript in both directions and gates application traffic on confirmation. Independent protocol review, durable device identity and physical qualification remain open. |

| SE FPGA requirement | Current evidence and remaining work |
| --- | --- |
| Physical FPGA validation | Repeat full device tests through the public host interface, including power interruption. |
| Signed field updates | Port the RoT signed recovery demonstration to the standalone image. Test rollback and power loss on actual storage. |
| Authenticated host SPI | The legacy host slave is a stub. Bind the Crypto session protocol to a SystemVerilog transport and authorized dispatcher. Storage SPI is separate. |
| Host SDK | The APB C driver and [experimental Python session client](channel.md#experimental-python-host) exist. The client runs against simulation pipes. Deliver the SPI adapter, authorized command API, examples and hardware tests. |
| Device identity | Establish an independently provisioned device credential with protected key use and retirement. |
| Attestation | Bind fresh challenges to measurements and identity. Verify externally and reject replay. |
| Secure provisioning | Replace synthetic grants and modeled roots with trusted enrollment, lifecycle locks and recovery procedures. |
| Central alert controller | Aggregate faults, define escalation and verify isolation, wipe acknowledgments and restart policy. |
| Tamper response | Exercise digital handling on FPGA. Qualify sensors, physical protections and fault response on silicon. |

## 1. Crypto on FPGA

The [evaluation archive](crypto-package.md) provides the APB4 mailbox,
hardware sequencer, ML-KEM-768 engine and volatile slots. The
[CPU-independent service](crypto-core.md) requires its own FPGA build.
The Ibex-based [ULX3S fixture](guides/ulx3s-crypto.md) supplies a synthetic grant and
lifecycle transition. Its LEDs show command completion. Only simulation
checks that the internal sessions match. The [full Crypto profile](ip-family.md#quarc-crypto--cryptographic-subsystem)
includes the RoT authority and additional services.

Use these FPGA release checks alongside the work order above. Record
results against an exact revision and configuration.

1. **Establish the baseline.** Run the mailbox, board loopback and
   integrated service tests. Check public transfers, private session
   agreement, malformed reports, APB errors, watchdog expiry and
   withdrawal of access. Reproduce the evaluation package from a clean
   checkout. Track board timing and fabric-port timing independently.
2. **Make the service usable.** Provide a versioned register contract,
   portable driver and host example with bounded waits, typed errors,
   interrupt and polling modes, cancellation and ownership transfer.
   Give a private consumer a revocable session reference. Demonstrate
   key agreement through a public test result without exposing keys.
3. **Complete security dependencies.** Connect live RoT authorization,
   lifecycle and trusted caller identity. Define slot permissions, durable
   key custody, provisioning, rotation and retirement. Test stale handles,
   reset, interrupted writes, replay rejection, fault handling and wipe
   acknowledgments. Prove isolation across abort and ownership changes.
   Keep the private Ibex reference separate from the CPU-independent RoT and Crypto cores.
4. **Complete entropy and algorithms.** Finish the SystemVerilog entropy
   and DRBG path, including startup health, reseed and failure handling.
   Measure the FPGA source on hardware. Finish ML-KEM interoperability
   coverage. Implement ML-DSA-65 verification first, then signing and
   key generation with separate key permissions. Check published vectors,
   negative cases, temporary memory cleanup and shared engine arbitration.
   Record resource use and operation latency for the integrated build.
5. **Complete session services.** Reproduce the [channel checks](channel.md)
   with the reference peer. Obtain independent protocol review and
   qualify key lifetime, identity enrollment and physical resource use
   before binding the SE transport.
6. **Qualify the FPGA release.** Run the full service on a physical board,
   exercising boot, private operations, denial, reset, revocation and
   recovery. Record board revision, tool versions, firmware and bitstream
   digests, timing, observed outputs and unresolved assumptions. Require
   passing regression, formal checks, measured 25 MHz operation and a
   reproducible integration package. Document any target change if the
   complete profile outgrows the ECP5. Preserve the full feature set.

Start with these checks from the repository root using the
[development prerequisites](guides/development.md).

```sh
make -j1 test-crypto-mailbox test-ulx3s-crypto
make -j1 test-crypto-soc test-crypto-driver test-crypto-driver-soc
make -j1 test-crypto-package test-channel-package test-se-reference-package
```

Run the broader vector, formal and FPGA implementation suites at
milestone boundaries. A missing board blocks physical evidence only.
Keep development and simulation moving on independent items.

### Baseline results, 28 December 2026

The mailbox and integrated Ibex service tests passed, including PMP
setup, slot and lifecycle denials, ML-KEM known answers, implicit
rejection, abort and watchdog recovery. The ULX3S simulation completed the three
operations in 1,254,254 clocks and passed all four failure cases.
The evaluation package reproduced byte for byte and passed its
extracted mailbox and integrated lint checks. The board test uses
synthetic inputs. No physical board result is recorded for this run.

The [portable C driver](crypto-mailbox.md#portable-c-driver) covers all
three public commands, polling, IRQ waits, cancellation and abort. The
mailbox test uses a simulated service for transfer faults. The
integrated driver test passed on the private Ibex and ML-KEM RTL in
2,479,321 simulated clocks. It checked the locked PMP map, public
known answers, internal session agreement, denials, cancellation
during decapsulation and slot invalidation after reauthorization.
The platform adapter and ownership changes still need physical FPGA tests.
Connecting this service to the [private packet consumer](session-packets.md) remains open.

The [retained slot wrapper](key-slots.md#retained-slot-integration-with-the-key-enforcer)
connects the enforcer to one warm-reset-retained slot. Simulation covers
key generation, recovery and decapsulation with the private engine.
The [ULX3S retained profile](guides/ulx3s-crypto.md#retained-key-board-profile)
adds the APB service, grant checks, lifecycle and watchdog. Its fixed
single-owner lab grant cannot authenticate a host. The default images
remain volatile. The separate [storage controller](key-record.md) tests
authenticated storage and recovery with a modeled protected anchor.
The [private ML-KEM integration](key-record.md#private-ml-kem-integration)
recovers the key and checks decapsulation after a simulated power
interruption. The [SPI F-RAM board profile](guides/ulx3s-crypto.md#encrypted-spi-f-ram-board-profile)
connects the same controller to the service and a concrete SPI backend.
The [private OTP profile](key-record.md#cold-recovery-with-a-private-otp-partition)
recovers the device key and published epoch from a modeled write-once
partition after a cold reset. A dedicated OTP word allows permanent
revocation even after the log fills. The [managed profile](key-record.md#managed-lifecycle-and-durable-revocation-intent)
retries revocation after cold reset using the published RMA state in
simulation. A [separate FPGA self-test](guides/ulx3s-crypto.md#managed-ml-kem-lifecycle-self-test)
exercises the managed wipe handshake with emulated OTP. Physical
provisioning, protected lifecycle storage, macro
binding and storage qualification remain open.

### C1 — entropy and generator status

The active [private entropy adapter](../rtl/kem_entropy.sv) reads a
registered TRNG response that lasts one cycle. If the consumer withdrew
ready after the read, the previous adapter returned to polling and lost
that word. The adapter now holds the response until one acceptance,
reset or a health alarm. It presents zero when invalid. The normal
ready path takes the same number of cycles.

The [adapter proof](../formal/kem_entropy.sby) treats response data
and alarms as arbitrary. It checks stability while stalled, invalidation
after transfer, reset or alarm, and clearing of the holding register.
The simulation also exercises the actual TRNG controller with simulated
noise and a forced stuck input. Neither check measures physical entropy.

The [standalone generator](../rtl/drbg.sv) preserves the custom SHAKE256
reference sequence and shared Keccak port for regression. Eight fresh
32-bit seed words are required for a reseed. Generate requests accept
1–104 bytes. The next request after 1,000 generations needs a reseed.
Reads consume one word each and pad a partial final word with zeros.
Invalid commands discard unread output and require fresh seeding.
Submit commands only while ready. A soft reset clears local state and
waits out any outstanding permutation before accepting another request.
The shared permutation hardware has its own reset.

This compatibility block stays outside the Crypto file list. Its MMIO
seed interface and custom construction are unsuitable as evidence for
production key generation. The default KEM path retains its existing
[conditioning and masking flow](key-slots.md). The optional
[private HMAC_DRBG path](crypto-random.md) adds SHA-256 conditioning,
startup seeding, automatic reseeding and alarm-driven invalidation.
The full-interval regression checks all 32,800 accepted output words
across a default reseed and tests a stuck source during output stalls.
The [isolated ULX3S recorder](guides/ulx3s-entropy.md) is ready for
physical measurements. The FPGA source and entropy budget remain
unqualified.

```sh
make -j1 test-trng test-kem-entropy test-drbg test-crypto-random
make -j1 formal-kem_entropy
make -j1 test-crypto-soc test-crypto-driver-soc
```

## 2. Crypto ASIC IP

Freeze the tested interface and memory requirements. Bind qualified
SRAM, protected storage and entropy interfaces for a reference process.
Recheck reset, clock crossings, scan isolation, lifecycle, zeroization
and functional equivalence. Exercise mapped known answers. Measure area,
power and timing across agreed corners. Require a routed reference with
extracted timing, electrical checks, DRC and LVS. Deliver constraints,
integration tests, technology assumptions, threat review and versioned
artifacts. Identify physical security claims that require silicon
measurements. The existing RoT layouts cover individual dependencies only.

## 3. Standalone SE on FPGA

Integrate the qualified Crypto configuration behind dedicated Ibex,
locked PMP and 32 KiB data RAM. Complete signed field boot and recovery,
device provisioning and identity, attestation, authenticated host SPI,
session protection, host SDK, lifecycle-controlled debug, alerts and
tamper response. Verify on hardware through the public host interface,
including physical power interruptions and recovery. Keep private keys
inside Crypto. Reuse shared services and report any required IP changes
back through Crypto regression.

## 4. Standalone SE ASIC and silicon

Revisit process, SRAMs, nonvolatile storage, pads, test strategy, cost
and clock targets with the complete FPGA profile. Resume
[physical experiments](se-silicon.md) against that design. Require
full-chip signoff, manufacturing provisioning and a reviewed bring-up
plan before fabrication. Qualify operation, entropy, fault response,
leakage and key erasure on silicon before production use.
