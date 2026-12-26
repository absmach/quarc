# Embedded RoT design record

This record explains why Quarc exposes a portable authorization interface.
The [interface contract](rot.md) defines signal behavior. The [technical
decisions](ip-decisions.md) describe the security assumptions in detail.

## 25 December 2026 — separate policy from the boot sequence

The standalone secure element checks a fixed ROM and confirms startup
after memory protection is established. A replaceable image raises a second
question. Even if it is authentic, can it safely become the oldest version
the device will ever accept? A signature cannot establish application
health or guarantee that recovery will survive a policy change.

We chose one set of lifecycle, rollback and storage primitives with separate
boot sequencers. The embedded wrapper grants a trial, accepts independent
health evidence and permits publication only with eligible recovery.
The standalone boot path retains its own startup sequence.

| Alternative | Reason for the decision | When to reconsider |
| --- | --- | --- |
| Duplicate policy in each product | Fixes and proof obligations would diverge across implementations | A genuinely independent trust or version domain requires a separate authority |
| Require the full secure element for every boot | Basic authorization can use an existing trusted execution environment | The platform cannot isolate verification or needs independent key custody |
| Include the loader and package parser in the policy block | This would tie the interface to media, release formats and a larger trusted code base | Several independent users need the same separately testable adapter |
| Raise the floor as soon as verification succeeds | An authentic but unusable update could disable the last working recovery path | Only with a separately demonstrated recovery invariant |

## 26 December 2026 — define a portable delivery boundary

The first integration review exposed a risk of encoding one deployment's
assumptions in the shared interface. Quarc now owns the policy contract,
reference stimuli and component evidence. Every integrator owns the binding
to its system, the provenance of each approval and the system-level tests.
Use the same release process for internal and external consumers.

A source ID is an opaque value within the supported range. The platform
assigns its meaning and authenticates the permitted use. A digest identifies
locked bytes. The verifier also checks their target, extent, mapping and
signing authority. The wrapper compares the returned transaction identity.
This split permits different verification algorithms and media without
adding a policy bypass.

Record changes here with the date, engineering constraint, alternatives,
decision, test evidence and remaining assumptions. Keep deployment names,
repository references, maps, package layouts, traces and measurements in
the consuming project's records. Publish a synthetic reproducer when a
downstream observation motivates a shared fix.

## 26 December 2026 — share the sealed identity snapshot

The [first FPGA comparison](rot-ecp5.md) identified four copies of the
signing identities. In the combined profile the arbiter and runtime reader
both remembered the same sealed pair, but captured it at different times.
That created a recovery problem. If the first runtime snapshot differed
from the factory seal, the arbiter rejected it while the reader remembered
the conflicting pair. Subsequent matching snapshots could still fail until
cold reset. The [integration test](../tb/tb_rot_storage.sv) reproduced this
behavior at revision `0516e7f` with a substituted backup identity.

Use one cold-reset identity pair across sessions, captured on the first
sealed, valid read. The reader still requires its own live sensing handshake
before trust. Only the combined profile enables capture during maintenance.
The standalone reader retains its original interface and behavior. Keep factory job values
separate from the sensed identities so expected data cannot be replaced
by its own readback. The storage proof checks capture,
retention and equality with the live pair whenever trust is granted.

## 26 December 2026 — reuse the sealed pair for retirement

A retirement job changes a mask. Its identity check asks whether both
sealed identifiers remain unchanged. The integrated controller already
holds that evidence. Use the same frozen pair for both runtime and
retirement checks, including during readback. This avoids multiplexing
the provisioning registers between two owners. The standalone retirement
controller still captures its own reference at job submission.

This choice removes a redundant copy and makes the pinned pair a shared
dependency. The logical proofs check retention, capture and live equality.
They do not model physical faults in the registers or common-mode failures.
Revisit redundancy when specifying fault detection for a physical device.

## Access and reset review

The following obligations apply to the complete system. The wrapper
supplies permission levels. The platform must enforce them at every path.

| Phase | Instruction fetch | Candidate data and mapping | Policy writes |
| --- | --- | --- | --- |
| Reset or unavailable policy | Blocked | Isolate stale requests and replies | Quiesce and resolve pending operations |
| Load | Immutable code only when authorized | Bounded loader writes before locking | Disabled |
| Verification | Immutable code only | Read-only to the verifier, frozen for all writers | Disabled |
| Trial | Approved extent only | Keep the measured mapping locked | Disabled until health and recovery are accepted |
| Publication | Blocked | Hold locks and drain pending accesses | One inactive-bank update followed by atomic selection |
| Confirmation | Same approved extent | Maintain locks through use | No further writes for this attempt |
| Fault or service | Blocked | Contain all masters and honor wipe requests | No new release publication |

- On warm reset withdraw grants, flush queued responses and reverify retained
  bytes under a fresh attempt ID. On cold reset flush producers before IDs
  can repeat and sense protected state again.
- Before a clock or power transition isolate grants and outstanding accesses.
  Budget verification separately from loader progress and bound the whole
  attempt. A timeout ends the attempt without authorizing another source.
- Test alternate masters, writable aliases, stale fetches and debug in every
  phase. A CPU permission check alone cannot establish system isolation.

## Worked example of interrupted publication

Assume a minimum security version of 6, an approved candidate at 7 and
recovery at 6. These numbers illustrate one version domain.

| Interruption point | Durable floor | Restart requirement |
| --- | --- | --- |
| Candidate fails trial | 6 | Retain a working release at 6 or higher |
| Trial passes but recovery is still at 6 | 6 | Withhold commit and preserve the working fallback |
| Independent recovery at 7 verified and protected | 6 | Recheck eligibility on restart |
| New bank written, old selector still durable | 6 | Use the selected record, even if the other bank looks newer |
| Selector switch interrupted | 6 or 7 | Resolve the physical operation and read the atomic selector before release |
| Selector durable, acknowledgement lost | 7 | Reject version 6 everywhere and reauthorize execution from scratch |

If the selector or selected record cannot be trusted, halt. Never choose a
lower floor to restore availability. The example assumes durable atomic
selection and freshness protection. The FPGA model cannot establish either
physical property.

## Evidence required for adoption

Use the [focused checks](rot.md#focused-evidence) to establish component
behavior. For each integration, retain independent evidence of authenticated
boot on every source, denial on invalid policy, bounded fallback, interruption
at every publication step, isolation of trusted inputs and regression of
existing behavior. Record the pinned revision and unresolved risks.
A passing component test leaves those system obligations open.
