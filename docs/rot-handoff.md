# Platform adapter transaction trace

The [RoT fixture](../tb/tb_quarc_rot.sv) drives a Locked device with a
retained floor of 6. The primary verifier never replies. The supervisor aborts that
attempt, retries from recovery and approves a release at version 7.
Storage delays both writes. The point of the example is to define the
timing of [the private ports](rot.md#integration-contract). All verdicts,
health evidence and storage are simulated.

## Reproduce

Run `taskset -c 0 make -j1 test-rot lint-rot` from the Quarc root, using an
available CPU. The test compares `build/rot-handoff.csv` with the
[reference trace](../tb/vectors/rot-handoff.csv). Review timing changes
with the adapter owner before replacing the reference. The CSV captures
signals **immediately before** each rising edge. A transition accepted
on edge 10 is visible in row 11. The ID and source columns show the
sequencer's inputs even when start is low. The selector and bank enables
are binary. The floor is hexadecimal. An unavailable floor reads
`ffffffff`, which is also a possible maximum version. Gate access on
authorization signals, never on a diagnostic value.

| Cycle | Platform or storage action at the edge | Permission visible in that row |
| --- | --- | --- |
| 0 | Start primary, attempt 1, source 0. ROM has already established the locks | ROM only |
| 1–3 | No verifier reply. The three-cycle wait is a fixture choice | ROM only, verifier ready |
| 4 | Supervisor asserts abort. It records the timeout independently of the RoT failure code | Neither ROM nor application |
| 5–7 | Recover the selected record and lifecycle. Real storage can hold validity low for longer | Neither |
| 8 | Recovery and trust inputs are valid | ROM only |
| 9 | Start recovery, attempt 2, source 1 | ROM only |
| 10 | Verifier echoes attempt, source and digest with version 7 and successful signature and key checks | ROM only |
| 11 | Supervisor supplies matching trial health | Application trial |
| 12 | Supervisor requests commit with eligible recovery at version 7 | Healthy application, confirmation still low |
| 13–16 | Hold one bank 1 request. Acknowledge on 16. The fixture changes the verifier version input to 99 after acceptance | Neither |
| 17 | Controller checks the complete staged record | Neither |
| 18–21 | Hold one selector request. Acknowledge on 21 with the old selector still visible | Neither |
| 22 | Read back selector 01 and verify bank 1 | Neither |
| 23 | Floor 7 is available. Rollback controller samples completion | Neither |
| 24 | Confirmation is visible for the same attempt, version 7 | Confirmed application |

The supervisor controls the time spent waiting for verification, health
and commit. The trace compresses these decisions into adjacent cycles.
A real product must obtain independent recovery evidence and protect that
slot through publication. The fixture makes no claim that the boot source
alone is a suitable fallback.

## Adapter responsibilities for review

- **Reset and retry.** The supervisor owns the independent timer. On abort close fetch,
  invalidate outstanding responses and clear stale authorization queues.
  Keep the attempt counter outside run reset. Before reusing IDs after cold
  reset, flush all producers and consumers. Repeat measurement after reset.
- **Handoff.** The platform must quiesce the ROM fetch stream before transferring
  control to the approved entry point. Drain or invalidate pending fetches
  and prevent writes or remapping. The two enables authorize regions. They
  do not implement a CPU stall, PC transfer or instruction flush.
- **Publication.** Before issuing commit, The platform must be able to stop application
  execution safely. Keep the supervisor, RoT and storage clocks running while
  the CPU waits. Acknowledge each held request exactly once. On success
  resume the same approved image. On failure discard execution state.
- **Clock crossings.** The fixture uses one clock. For separate domains,
  carry each request, identity and payload together through a handshake
  or asynchronous FIFO. Hold the payload until captured and return one
  response to the initiating domain. Synchronize reset release in each
  domain. Isolate permissions across stopped clocks and power transitions.
  Review the actual CDC and reset paths in the target system.
- **Storage replies.** The wrapper halts with code 1 on an acknowledgement
  outside an active bank or selector request, including a pulse stretched
  into readback. A stale reply coincident with a new request has no tag on
  this interface. The adapter must drain or fence old transactions and
  re-sense storage before reasserting validity. Add transaction tags in a
  future revision if the adapter cannot provide that guarantee.

## Additional regression cases

The test also checks stale health and commit IDs, unexpected and held
acknowledgements, loss of trust before selector programming, and abort
while bank programming is stalled. In a separate lost-reply case the
physical model reports a completed selector change only on re-sense.
The wrapper restores floor 8, requires a fresh trial and rejects source 2 at
version 7. Physical durability remains an external assumption.

The [storage proof](../formal/policy_store_proof.sv) independently tracks
the accepted request across arbitrary delays. It checks request stability,
readback before publication and monotonicity under reset and torn bank
writes. Its memory model applies writes on acknowledgement. Physical
completion without an observed reply is a simulation scenario. The proof
does not guarantee eventual completion or validate a platform adapter.
