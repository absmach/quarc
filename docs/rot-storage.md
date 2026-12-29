# Shared signing-anchor storage interface

Use [quarc_rot_storage](../rtl/rot/quarc_rot_storage.sv) to share one
protected signing-anchor adapter across three private clients. Compile the
[storage file list](../rtl/rot/quarc_rot_storage.f) alongside the
[policy file list](../rtl/rot/quarc_rot_v1.f). The [two-bank lifecycle and
version store](policy-store.md) remains separate. It needs atomic publication
and repeated updates, while the signing identities are sealed once.

## Ownership

A trusted supervisor selects exactly one session. Grant inputs must come
from protected hardware. The wrapper has no host registers.

| Held request | Owner | Required authority | Result |
| --- | --- | --- | --- |
| 001 | [Runtime reader](rot-anchors.md) | Fresh sealed pair and usable retirement mask | Trust and signer permissions only |
| 010 | [Factory programmer](rot-provision.md) | Valid Manufacturing policy, factory grant, isolation and prerequisites | Primary, backup and seal requests |
| 100 | [Retirement controller](rot-retire.md) | Valid Locked policy, retirement grant, isolation and eligible release and recovery | One retirement request |

The supervisor must independently block boot, debug and other writers
before asserting isolation. Keep trusted policy sensing available during
maintenance. Use the actual protected lifecycle and floor. Never derive
authorization from a diagnostic register or bind isolation to a constant.
The controller does not advance lifecycle or authenticate supervisor jobs.

1. Assert cold reset at power-up. Between sessions assert warm reset or
   abort for at least one rising edge, including at the policy wrapper.
   Drain outstanding physical writes and replies. The shared controller
   waits for a sampled low on sense validity after reset.
2. Hold the selected request until reset or abort. Zero waits for a choice
   during selection. Multiple owners, changing an active request, loss of
   required authority and unexpected programming replies cause a fault.
   No request has priority over another.
3. Keep sense validity low until `sense_req_o` rises. Supply a coherent
   protected snapshot and hold it valid. The controller gives the selected
   client a separate preparation edge before requesting the snapshot.
   The supervisor must bound all waits.
4. For maintenance, pulse `start_i` on readiness and hold the approved
   job and evidence through completion. Accept each held `program_o`
   request once. Bits 0 through 4 select primary, backup, seal, primary
   retirement and backup retirement respectively. Only the first two
   carry `data_o`. Keep old readback through a single durable acknowledgement
   and provide updated values by the next edge.
5. On fault quarantine the adapter and resolve physical state before
   restarting. A successful maintenance pulse authorizes no execution.
   Start a fresh runtime session and reverify the selected image.

In runtime connect `trust_valid_o` to the RoT trust input. Combine
`key_allowed_o` and `recovery_key_allowed_o` with the respective trusted
verifier checks as described in the [reader contract](rot-anchors.md).
The policy wrapper controls execution. Runtime alone cannot program storage.

## Cross-session safeguards

The reader, controller and retirement engine share one pair of 256-bit
identity registers.
The first sealed snapshot pins both identities until cold reset, even when
the factory or retirement client owns the session. A later mismatched
snapshot faults the session without replacing either identity. After abort,
a fresh matching snapshot must still pass the retirement and validity checks.
Provisioning separately stores the authenticated job values against which
it checks new writes. Retirement compares the live pair with the sealed
snapshot through completion. It captures the target and versions separately.
Its standalone wrapper retains a private job snapshot for the same check.

The controller remembers observed retirement bits and any retirement request
sampled at the adapter. During the held write the old mask remains valid.
After interruption, even a runtime reader that never saw the write must
reject a snapshot missing the requested retirement. This deliberately
blocks a warm restart if a pulse may have failed. A physical review may
be needed before cold recovery. Cold reset clears local history. The
adapter must guarantee durable, fresh state and drain stale replies,
including replies that could coincide with a new request.

## Retirement supervisor

Add `-f rtl/rot/quarc_rot_maintenance.f` for the optional
[retirement supervisor](../rtl/rot/quarc_rot_maintenance.sv). It transfers
one confirmed boot decision across client isolation. Its inputs are
private, synchronous hardware signals. The platform authenticates each
job independently and supplies the grant, target and authorized attempt.
The supervisor has no command decoder or authority to grant a job.

The same list includes [quarc_rot_freeze](../rtl/rot/quarc_rot_freeze.sv).
Route **all** slot A, slot B and selector mutation strobes through
`write_i[2:0]` and drive the adapter only from `write_o`. Include erase,
program, remap, repair, DMA and debug access in this arbitration.
`media_idle_i` means no outstanding mutations. Read-only staging may
continue. Keep the epoch and error indication independent of these outputs.

After reset provide a quiet edge with freeze and verdict low. Pulse
`freeze_i` after draining writes and **before** reading the images.
Use `protected_o` for the verifier and supervisor lock inputs. A write
request during freeze is suppressed. A changed epoch, busy writer, error
or attempted mutation withdraws protection and halts the session. A
trusted verifier supplies a single one-hot `verified_retire_i` pulse
for this frozen pair. Only then can capture, grant and target reach the
supervisor. Connect its completion and fault back to the interlock.
Keep both modules on the same maintenance reset, separate from the boot
client. Writes remain blocked through completion or failure until reset.
Hold external writers in reset during platform recovery. An unmediated
write path or an independently reset lock breaks this contract.

Run `make formal-rot_freeze` to check exclusion, target retention, epoch
continuity, and the requirement for a verified pulse before a held grant.

1. Sample both grant and capture low after reset or abort. While both
   images and their mapping are locked, pulse capture for one cycle.
   Supply the confirmed floor, common verified signer, attempt and
   recovery version from the boot verifier. Zero signer means ineligible.
   Independently supply valid Locked policy, current floor and fresh
   sealed anchors. The target must leave the verified signer active.
2. Hold grant, target, attempt, policy, media protection and epoch
   through completion. The epoch must cover both images and their
   mapping, change on every modification and never wrap within a job.
   Withdraw protection on any loss of integrity or continuity.
3. On `isolate_o`, block execution, debug and other writers. Reset the boot
   client separately. Acknowledge actual isolation on `isolated_i` and
   drain sense validity. Maintain the independent policy and media lock.
4. Use `enable_o` to select and release the storage retirement client
   from reset, grant it ownership and qualify both signer decisions.
   Keep the shared controller reset between owners. Connect `start_o`
   to storage start, `signer_o` to both signer ports, the independent
   floor to release version and `recovery_version_o` to recovery version.
   Feed back ready, done, fault and the fresh adapter snapshot.
5. The supervisor compares both identities before launch and throughout
   programming. Success pulses for one cycle after verified readback.
   Success and fault hold isolation until reset or abort. External reset
   logic must keep execution blocked through fresh boot authorization.
   A withdrawn request cannot undo a physical pulse already issued.
   Drain the adapter and recover durable state before retrying.

Run `make test-rot-maintenance` for the [storage integration cases](../tb/tb_rot_maintenance.sv)
and `make formal-rot_maintenance` for the [supervisor proof](../formal/rot_maintenance.sby).
The proof checks capture, isolation, held evidence and terminal states
with arbitrary inputs after cold reset. It assumes no physical storage
behavior and covers both retirement targets and a changed media epoch.

## Verification

Run `make test-rot-storage` for lint and an [integration test](../tb/tb_rot_storage.sv)
using the real policy wrapper with synthetic verifier and storage inputs.
It exercises manufacturing, runtime trial, retirement, denied and accepted
signers, competing owners, stale and substituted snapshots, lost replies
and interrupted programming. Tests change a signer on the acknowledgement
edge and during readback, and submit retirement on the first valid snapshot.
Lifecycle changes are fixture inputs.

Run `make formal-rot_storage` for the [controller proof](../formal/rot_storage.sby).
With a cold first edge, later inputs are unconstrained. Assertions check
exclusive ownership, programming and runtime isolation, grant prerequisites,
retained identities and retirement masks, and fault persistence. Retirement
requests and completion require both live identities to match the pinned
pair and both signer decisions to match the survivor. Covers
reach all three clients and an owner conflict. Physical programming,
clock crossings and external trust evidence require platform validation.
