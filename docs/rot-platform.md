# Flash and platform diagnostics

These optional SystemVerilog blocks connect [A/B slots](rot-slots.md)
and [trial health](rot-health.md) to protected hardware. The
[reset fixture](../tb/tb_rot_powercut.sv) shows the connections.
Both blocks use the policy clock and require sampled reset. Keep all
control, response and grant signals private to trusted hardware.

## Flash adapter

For a complete pin interface with a two-sector selector journal see
[SPI NOR firmware storage](rot-nor.md).

Compile `rtl/rot/quarc_rot_flash.f` and use the same `AddrBits` as the slot
controller (1–29). Connect its logical request, write, address and data
to the adapter. Return idle, done, error and read data. During
[repair](rot-repair.md), route the adapter's raw response through the
repair controller before the slot input. Supply the actual install grant
and drive `repair_i` from the authorized repair install signal.

Reserve two disjoint, independently erasable banks. Each needs space for
one header plus 2^AddrBits words, rounded up to whole erase units.
Keep recovery, policy and the atomic selector outside both banks.
The first read senses the selector and pins the opposite bank as the
only write target. A corrupt selector requires repair and reserves A.

| Command on `launch_o` | Physical operation |
| --- | --- |
| `selector_o` | Read the atomic preference or replace it when `program_o` is high |
| `erase_o` | Erase the entire indicated bank to ones, including its length |
| `program_o` without `selector_o` | Program `data_o` at the indicated bank and word offset |
| All three low | Read the indicated bank and word offset |

Offset zero holds the length. An erased length exceeds capacity so it
cannot boot. The adapter converts logical invalidation into erase,
requires sequential programming from offset one and permits sealing only
with the number of completed data words. The slot controller still owns
policy confirmation and publication readback. The adapter alone cannot
authenticate an image or authorize publication.

- Assert `idle_i` only when ready to accept the one-cycle launch, with all
  stale responses drained. Sample the full command on that edge. Reply
  on a later edge with a single `done_i` pulse and read data, or signal
  `error_i`. Complete writes only after durability. Never cancel a physical
  operation by withdrawing its logical request.
- Hold the logical command stable until completion. Loss of write authority,
  illegal ordering, a changed request, error or timeout faults the session.
  Abort both clients together and drain the backend before reuse. Size
  `TimeoutBits` for reset drain and the slowest transaction including wait
  for idle. The default 25 bits give about 1.34 seconds at 25 MHz. Also
  size the outer fallback and repair deadlines for the full operation.
- Supply atomic old-or-new selector replacement, independent erase units,
  error correction, wear management and isolation against replay in the
  device-specific backend. Verify page programming restrictions there.
  Policy persistence has a [separate port](rot-managed.md).

## Diagnostic supervisor

Compile `rtl/rot/quarc_rot_supervisor.f` with `rtl/rot/quarc_rot_health.f`.
The supervisor instantiates the trial watchdog. Feed it the accepted trial,
source and attempt, an observed progress event, independent protection
status and platform alerts. Return its health outputs to policy.

After progress the supervisor pulses `test_o` once. Capture the source and
attempt on that edge. An isolated diagnostic engine must perform a fresh
check and pulse `result_i` on a later edge with both identifiers and
`passed_i`. Premature replies, mismatches, lost protection, an alert,
changed source or expiry fail the trial. Flush outstanding results between
attempts. Continue enforcing protection and alerts outside trial through
platform execution and commit gates. The trial decision is single use.

## Evidence and limits

- `make test-rot-platform` exercises illegal flash commands, missing and
  changed responses, diagnostic faults and expiry.
- `make formal-rot_flash formal-rot_supervisor` checks command bounds,
  target selection, write ordering and diagnostic authorization. Coverage
  uses shortened timers.
- `make test-rot-powercut` exercises 144 update and 204 repair restarts,
  three lost selector writes and 201 cuts before durable repair replies.
  Each of three selector states sees a partial erase, 64 masked word
  programs, a masked seal and an interrupted atomic switch retaining the
  old value. The acknowledged sweep covers the new selector. The fixture
  checks the original slot, recovered floor and selected image.

The fixture uses retained arrays, a simulated instruction fetch and a
modeled diagnostic and verifier. It cannot qualify a physical flash part,
brownout behavior or the independence of a platform diagnostic engine.
