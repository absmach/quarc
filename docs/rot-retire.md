# Retiring a signing authority

The optional [retirement controller](../rtl/rot/quarc_rot_retire.sv)
requests one irreversible change to the [sealed anchor pair](rot-anchors.md).
It permits either key to be retired while both are available. The remaining
key must authenticate both the installed release and its recovery path.
This design supports a single transition per pair. It cannot replace a key
or retire the last usable signer.

| Current mask | Requested mask | Required signer for both images |
| --- | --- | --- |
| 00 | 01 | Backup |
| 00 | 10 | Primary |
| Any other combination | Denied | No write |

## Trusted maintenance protocol

1. Authenticate a device-specific retirement job independently of the
   potentially compromised key. Keep the controller inaccessible to normal
   host and application software. Hold the factory sequencer, boot clients
   and runtime reader in reset. Invalidate previous approvals. Block changes
   to images, mapping, rollback policy and anchors throughout the job.
2. Assert reset for a rising edge. After release, sample a low
   `sense_valid_i` before presenting a fresh protected snapshot. Supply a
   sealed, distinct pair and valid Locked lifecycle with a nonzero floor.
   Obtain policy from a trusted source that remains live during isolation.
3. Independently verify the installed release and a bootable recovery
   image under the proposed policy. Bind both results to the current job,
   exact protected bytes, purpose, target and actual signing key. The
   supervisor supplies `release_ok_i` and `recovery_ok_i` with these
   guarantees. The hardware checks both signer IDs and requires
   `recovery_version_i >= release_version_i >= floor_i`. This preserves
   eligibility if the release is subsequently committed. Retirement itself
   leaves the version floor unchanged.
4. Hold `grant_i`, `isolated_i` and all evidence through completion. Pulse
   `start_i` for one edge with `ready_o` high. Readiness allows submission.
   Invalid jobs fault. Present the requested one-hot mask on `retire_i`.
5. Accept each held `program_o` once. Preserve the old sense values through
   the single durable `program_ack_i` edge. Present refreshed readback at
   the next edge. The controller checks the exact mask and unchanged anchor
   pair before pulsing `done_o`. Any uncertainty must raise `sense_error_i`.
6. Return to runtime only after quiescing the adapter, independently sensing
   the result and reauthorizing boot. Never use completion as execution
   approval. A fault latches until reset or abort.

## Identity checks

The standalone controller captures both identifiers on submission. In the
[combined configuration](rot-storage.md) the engine uses the sealed pair
already pinned by the reader. A job submitted on the first valid sense
edge captures the pair before the first possible programming request.
Both configurations compare live readback against frozen identities during
the write, after acknowledgement and at completion. Even a change to the
key being retired must suppress the operation.

## Interruptions and limits

A supervisor must bound each attempt. Loss of authorization withdraws the
request but cannot undo a physical pulse. Once a request has been sampled,
the controller blocks new programming through warm reset and abort. It
also remembers any nonzero mask reported with valid, error-free sensing.
A held request can continue while awaiting its first acknowledgement.

After an interruption, drain the adapter and re-sense. An exact durable
result can be validated independently even if completion was lost. A blank
result after a possible pulse requires physical review and cold recovery
before a new authorization. Quarantine unexpected or ambiguous results.
Cold reset clears local history. The physical adapter must prevent replay,
preserve all programmed bits and report partial writes.

The [shared controller](rot-storage.md) provides arbitration. The
retirement path relies on trusted external evidence.
It cannot prove that a supervisor obtained fresh signatures or that storage
survives power loss. Physical programming and the standalone board remain
outside this fixture.

## Evidence

Run `make test-rot-retire` for lint and [simulation](../tb/tb_rot_retire.sv)
with synthetic keys, irreversible simulated bits and the runtime reader.
Run `make formal-rot_retire` for the [controller proof](../formal/rot_retire.sby).
After an initial cold reset edge inputs are unconstrained. Assertions cover
write isolation, survivor and version checks, stable job capture, retry
exclusion, fault handling and exact readback. Reachability traces exercise
both successful masks and a missing write.
