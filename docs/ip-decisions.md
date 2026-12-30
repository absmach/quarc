# Quarc IP family technical decisions

Recorded 25 December 2026. Read with the [family strategy](ip-family.md)
and [draft port contract](rot.md).
**Adopted** identifies an architectural choice. **Proposed** identifies a
design that needs review or measurement. **Open** identifies a decision
with insufficient evidence. An adopted requirement can still lack RTL.

## D01. Compose three cumulative profiles — adopted

RoT supplies the execution and policy boundary. Crypto inherits it and adds
private operations. SE inherits Crypto and adds independent compute, memory,
identity and host services. Keep reusable blocks individually testable and
ship explicit supported configurations. A bare accelerator remains useful
as a component. Describe it as such when integration leaves RoT to its host.

Quarc maintains one implementation of each shared policy primitive and
a common set of invariants. Each profile may use a different sequencer.
The SE confirms fixed-ROM startup after PMP setup. Embedded RoT authorizes a mutable
trial and needs separate release confirmation. Forcing both products through
the same boot sequence would confuse those two events.

**Review trigger.** A new consumer needs a distinct trust domain, independent
firmware lifecycle or second authority. Specify the boundary and version
domain before adding another copy of a policy controller.

## D02. Support the host CPU and preserve SE's private Ibex — adopted

The platform starts only immutable verification code on its own CPU. A platform gate
controls execution from program RAM separately from ROM entry. The SE uses
its dedicated Ibex with locked PMP and independent hardware enforcement of
key permissions. Do not remove either product's CPU protection to reduce area.

**Review trigger.** If the host CPU cannot isolate verification,
cannot fit the verifier and scratch space or misses an agreed deadline,
compare a larger ROM, a dedicated verification accelerator and an isolated
processor using matched constraints. A full SE requires an independent case
for private services or a separate physical boundary.

## D03. Define authority by hardware provenance — adopted

Assume untrusted host software, transport inputs, mutable firmware, update media,
payloads and descriptors. Treat stale bus responses, partial writes, resets,
faults and configuration mistakes as conditions to handle. Physical tamper
resistance and protection from invasive access require separate evaluation.

| Decision or asset | Trusted producer or owner | Required enforcement |
| --- | --- | --- |
| Program identity and executable bounds | Verifier measuring locked RAM and authenticated manifest | Fetch gate binds address, mapping, attempt and approved extent |
| Signing authority | Protected root policy and revocation state | Trusted key lookup and algorithm allowlist |
| Lifecycle, minimum version and service rights | Protected policy controller and provisioning authority | No general-purpose register or host opcode writes policy |
| PMP and RAM locks | Independently observed CPU and fabric state | Revoke permission on loss of either lock |
| Application health | Product supervisor with independent evidence | Separate from ordinary firmware progress writes |
| Recovery eligibility | Trusted verifier and protected slot manager | Recheck against proposed floor and future key policy |
| Key custody | Hardware enforcer and private datapath | No direct CPU, host, debug or DMA path to slots |
| Reset, clock validity and power isolation | Platform supervisor | Deny access while authority is unavailable or ambiguous |

A wire named `signature_ok_i` conveys a claim. Its producer, fan-in, clock
crossing and reset behavior determine whether that claim can be trusted.
Review the complete path for every authorization input. Document who can
drive it in production, manufacturing, test and simulation.

## D04. Protect the bytes that actually execute — adopted

Check bounds before address arithmetic, load with execution disabled,
drain all writers, freeze mapping and data, then measure the protected
region. Keep the lock through use. The signed target, length, padding,
entry point and digest must describe the same execution region. Deny
out-of-range fetches, wraparound, writable aliases and alternate remaps.
Invalidate stale prefetch, cached instructions and outstanding responses
before granting a new identity. A loader that needs to write must first
revoke execution and discard the old approval.

The independent fetch gate can keep RAM non-executable while the immutable
ROM installs the final locked PMP layout. Verify that ROM can still run,
read the candidate and perform a safe handoff. The exact PMP encoding,
bus boundaries and PC transfer are platform decisions. A PMP configuration alone
cannot restrict a separate DMA or USB master.

## D05. Separate cryptographic roles — adopted

- Firmware signatures authenticate release intent and metadata. The RoT
  validates the trusted result against current device policy.
- A digest identifies measured bytes. Keep different digest algorithms
  distinct in formats, tooling, test vectors and hardware interfaces.
- ML-KEM-768 establishes shared secrets. It provides no release signature.
  ML-DSA-65 is a planned signature capability. Use separate verification,
  device-signing and key-establishment permissions.
- Keep release private keys off-device. Device identity keys, owner keys,
  update roots and transport session keys have independent lifecycles.

**Proposed.** Evaluate reviewed Ed25519 verification in [reference ROM](rot-rom.md).
Measure total code and scratch requirements, including parsing and hashing.
Retain algorithm identifiers for future post-quantum signatures. The verifier
must reject unsupported algorithms and disallowed combinations even if the
host accepts them. A hardware SHA-256 digest engine alone cannot perform
Ed25519 verification.

## D06. Version the signed manifest separately — proposed

Each platform owns its release format and signing tools.
Publish one normative encoding and shared host, ROM and RTL test vectors.
The following describes the information to bind, leaving byte layout open.

| Signed information | Decision it protects |
| --- | --- |
| Domain separator, format revision, header length and critical extensions | Reject ambiguous cross-format interpretation |
| Product family, compatible silicon revisions and image purpose | Prevent cross-target or wrong-role substitution |
| Security version, release identity and policy generation where needed | Separate monotonic security policy from ordinary release ordering |
| Executable length, load region, entry point and final padding rules | Bind exactly the bytes and addresses the CPU may execute |
| Digest algorithm and digest | Bind the locked RAM measurement |
| Signature algorithm, key identity and allowed signing role | Select an independently trusted, currently authorized key |

Specify byte order, integer bounds, duplicate fields, trailing bytes,
unknown extensions and algorithm combinations. Sign the canonical protected
metadata including its payload commitment. Never accept a key solely because
the package contains it. Reject malformed or ambiguous encodings before
handoff. Bind the actual boot source to the current transaction. Permit
moving an approved image between slots only if its authenticated purpose
allows that use. Production must reject an unsigned legacy fallback.

## D07. Separate health, recovery and publication — adopted

A valid signature permits evaluation. A verified, policy-eligible candidate
may enter trial. Independent health approval permits the next decision.
A permanent update additionally requires a verified recovery route that
will work under the proposed policy. The integrator owns the health definition and its
trusted observation. Quarc owns ordering and monotonicity.

A higher release number need not raise the security floor. Use a higher
security version deliberately to exclude prior security generations.
Rollback to an earlier release remains possible when its security version,
signing authority, target and purpose are still admissible. Never lower a
committed floor to restore service. See the [interrupted update example](rot-design-record.md#worked-example-of-interrupted-publication).

## D08. Separate immutable anchors from mutable policy — adopted

| Storage class | Intended contents | Required behavior |
| --- | --- | --- |
| Immutable ROM and configuration | Initial verifier, fixed policy constants and format support | Review build and lock configuration distribution |
| OTP or equivalent protected root | Device class, anchor hashes, production restrictions and irreversible decisions | Trusted sense, explicit validity, isolated programming and readback |
| Protected mutable policy | Lifecycle and minimum version, future revocation or key-policy generation | Atomic publication, rollback protection, stale-record rejection and defined recovery |
| Replaceable media | Signed images, package metadata and payloads | Validate every load. Media never supplies its own authority |
| Volatile private state | Working keys, session material and scratch | Define cleanup on success, error, abort, reset and service return |

The [two-bank store](policy-store.md) presently encodes only lifecycle and floor.
Complement fields detect corruption. Authenticated storage and replay protection
are separate requirements. Two self-consistent historic banks plus an old
selector must never restore obsolete policy. A synchronous programming
acknowledgement certifies durability only when the physical adapter meets
that contract. OTP cannot generally overwrite an inactive bank indefinitely.

**Open.** Evaluate foundry OTP, protected rewritable NVM and a design using
a protected monotonic value with externally stored authenticated records.
Compare capacity, endurance, interrupted programming, read integrity, atomicity,
provable freshness, process availability, test access and cost. Define
unrecoverable failure behavior before choosing a technology. Never interpret
corrupt production state as a blank part.

## D09. Provision once and preserve recovery through rotation — proposed

1. A dedicated factory route proves that a device is eligible for initial
   provisioning. Restrict fixtures and record device and policy identifiers.
2. Install primary and backup trust anchors through an isolated interface.
   Validate readback, rollback initialization, recovery images and debug
   restrictions before irreversible locking. Never log private material.
3. Exercise interruption at every write and lock boundary. Only an authorized
   manufacturing process may resume incomplete provisioning.
4. Introduce a replacement signing authority under the current trust policy.
   Verify a usable recovery image and a primary image under the policy that
   will remain after revocation. Test both before retiring the old authority.
5. Advance revocation state and version policy with a recoverable ordering.
   Simulate mixed generations and power loss. Revoke stale approvals when
   policy changes. Define emergency recovery if one root is compromised.

The optional [anchor reader](rot-anchors.md) consumes two sealed identities
and their retirement bits. The [factory sequencer](rot-provision.md)
orders initial writes and checks the seal. The platform supplies protected
storage, authenticated grants and physical programming. The optional
[retirement controller](rot-retire.md) requires both images to use the
surviving signer before retiring one key. Replacement of sealed identities,
authority quorum and compromise procedures remain open.

## D10. Restrict debug and define service return — adopted

| State | Family intent | RoT draft behavior |
| --- | --- | --- |
| Manufacturing | Authorized factory setup with isolated test controls | No application entry |
| Provisioned | Validate personalization and recovery before lock | No application entry |
| Locked | Approved production operation with restricted diagnostics | Eligible after all boot checks, invasive debug off |
| RMA | Terminal service state with mandatory wipe | No application entry, wipe requested, debug off |
| Invalid | Halt access and report fault | No execution grant |

The existing SE transition from Manufacturing requires a valid device root
and occupied slot. RoT has no slots. An embedded profile needs a provisioning predicate
based on anchors, protected storage and recovery readiness before lifecycle
programming can be shared. The current RoT wrapper disables all transitions.

Owner enrollment remains optional. Specify physical presence, owner key
replacement, recovery, consent, data erasure and irreversible lock behavior
before enabling it. A future debug service must define privileges, duration,
audit evidence, scan and memory-test restrictions, and closure on reset.
An RMA acknowledgement must identify exactly which assets were erased.

## D11. Preserve verification and delivery boundaries — adopted

Make each supported configuration reproducible from its source manifest.
Keep mock trust inputs in fixtures. Require explicit evidence for every
consumer binding. A successful simulation exercises selected traces.
A proof establishes its written properties under its assumptions. Hardware
validation requires the actual storage, clocks, reset, memory and debug
paths. Record each separately. Evaluate authority and reset crossings again
whenever a port, clock domain, memory map or implementation technology changes.

## D12. Keep embedded Crypto independent of a processor — adopted

The [embedded APB core](crypto-core.md) sequences commands in hardware.
SE owns the private Ibex, PMP, firmware, boot ROM and processor data RAM.
The private engine, working memories and key enforcement remain reusable
Crypto RTL. Both integrations use the same public mailbox format.

The original Ibex service remains an SE reference for regression and
physical experiments. Preserve its measurements under that configuration.
The [package test](crypto-package.md) checks an explicit source allowlist
and runs the APB vectors from an isolated archive without processor
sources or firmware. Use the independent top for future Crypto FPGA
and ASIC measurements. Record the top and build options with each result.
