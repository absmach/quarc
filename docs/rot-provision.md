# Factory provisioning of signing anchors

The optional [SystemVerilog sequencer](../rtl/rot/quarc_rot_provision.sv)
writes two public key identifiers and requests permanent protection of
both fields. The [runtime reader](rot-anchors.md) checks the sealed pair.
These modules share a logical record. The [shared controller](rot-storage.md) can enforce exclusive adapter
access. The platform authenticates the job and isolates other masters.

## Factory authority

Keep the sequencer in reset outside authorized manufacturing. Never map
the controls onto a host bus. The trusted factory supervisor must provide
all three active-high grants throughout the operation, including readback.

| Input | Evidence required from the supervisor |
| --- | --- |
| `factory_grant_i` | Eligible manufacturing state and an authenticated, device-bound job specifying both identifiers |
| `isolated_i` | Runtime reader, execution, debug and other programmers excluded from the programming domain |
| `prerequisites_ok_i` | Verified recovery and release policy, initialized rollback state and adequate programming conditions |

The controller cannot establish these facts itself. The factory must keep
an authenticated record of the intended pair across interruptions. A blank
field cannot reveal what a previous job intended to put there.

## Synchronous adapter protocol

1. After reset or abort, drain outstanding operations and sample
   `sense_valid_i` low for at least one edge. Resolve any pending physical
   writes before raising validity. Provide fresh, integrity-checked fields.
   Report uncertain, partially programmed or uncorrectable cells with
   `sense_error_i`. Map erased fields to zero.
2. With `ready_o` high, pulse `start_i` for one cycle. Hold `primary_i`
   and `backup_i` stable until completion. Both 256-bit identifiers must
   be distinct and neither may be all zeroes or all ones. Retirement bits
   must be clear. A sealed device cannot enter programming.
3. Accept each held `program_o` request once. Values `001` and `010`
   program primary and backup respectively from `data_o`. Value `100`
   requests the seal. Preserve the old sense snapshot through a single
   `program_ack_i` pulse on durable completion. Present new readback by
   the next edge. Each write has a separate readback cycle with no request.
4. Only assert `sealed_i` after verifying permanent protection of both
   identities. Keep the independent retirement mechanism available. The
   one-cycle `done_o` requires matching sealed readback. Hold the job
   through this pulse, then disable programming and independently re-sense
   with the runtime reader before any lifecycle advancement.

## Interrupted jobs

Use an independent timeout. Reset or abort withdraws digital requests.
It cannot undo a programming pulse. A fault latches until reset or abort.
After reauthorization and fresh sensing, use the following rules.

| Observed state | Permitted action |
| --- | --- |
| Both erased | Begin with primary |
| Exact primary and erased backup | Program backup |
| Both exact and unsealed | Request seal only |
| Already sealed, including a lost final acknowledgement | Refuse programming and independently validate the sealed result |
| Unexpected bits, out-of-order data or uncertain readback | Quarantine for factory review |

Never infer a blank field from a failed read. Never retry a physical pulse
solely because an acknowledgement was lost. This sequence does not advance
lifecycle, write retirement bits or implement a physical OTP driver.

## Evidence

Run `make test-rot-provision` for lint and [simulation](../tb/tb_rot_provision.sv).
The simulated cells retain writes across controller resets. Tests exercise
a blank device, dropped and stretched acknowledgements, torn writes,
authorization loss, exact resume, failed seal readback and runtime handoff.

Run `make formal-rot_provision` for the [safety proof](../formal/rot_provision.sby).
After an initial reset edge, external inputs are unconstrained. The proof
checks write gating, job stability, field ordering, readback separation,
sticky faults and completion prerequisites. Cover traces reach a full job,
a seal-only resume and a failed seal. Physical persistence, authorization
provenance and eventual completion remain external obligations.
