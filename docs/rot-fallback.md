# Cold-boot fallback

[quarc_rot_fallback](../rtl/rot/quarc_rot_fallback.sv) sequences a
read-only boot from [A/B storage](rot-slots.md) and at most one attempt
from an independently protected recovery source. Compile with
`-f rtl/rot/quarc_rot_fallback.f`. The module has no processor, memory
write, policy commit or execution enable interface.

After the policy floor advances, power can fail before the A/B selector
changes. The preferred image can then be below the floor. Do not select
the inactive slot just because it contains bytes. Load the independently
protected recovery image and authenticate it against the retained floor.

## Integration

1. Select the supervisor only for cold boot. Hold all writers inactive.
   Apply a sampled cold reset to it and the policy, storage, image,
   verifier and execution clients. Protect the supervisor and every
   source selector against untrusted writes.
2. Connect `slot_ready_i` and `slot_fault_i` to the slot controller.
   Drive its start from `slot_start_o` and hold install low. The start
   pulse follows sampled ready by one cycle. Retain the grant. Use
   independent storage and policy ports with the required drain protocol.
3. Feed the [locked window](rot-image.md) source and fault, and the
   policy start-ready, trial, failure and storage fault signals to the
   supervisor. Drive the policy start and attempt ID from its outputs.
   Keep the same tag on the trusted verifier snapshot. In the first
   attempt only A or B (source 0 or 1) is admissible.
4. Route `flush_o` to downstream abort or reset, including pending
   bus responses, staging, verifier and CPU. Keep the supervisor itself
   alive across this internal flush. Preserve the policy's cold-reset
   attempt history. The integration must drain old requests and block
   stale completions before admitting new work.
5. On `rescue_o`, isolate the slot client and route a separate protected
   loader to the window. Accept `rescue_start_o` for one cycle after
   the flush. Supply source 2, fresh metadata, authorized signing key,
   expected digest and recovery bytes. Use attempt ID 2. Require fresh
   policy sensing, memory protection and signature verification. Prior
   [commit evidence](rot-recovery.md) cannot authorize this boot.
6. Gate execution on the policy outputs and all local protection signals.
   Maintain immediate isolation on faults. The sequencer samples
   failures on clock edges. Its Running state ends sequencing at trial
   entry. It does not confirm the trial or repair the selector.

## Failure behavior

| Event | Decision |
| --- | --- |
| Preferred slot fault during sensing or loading | Flush and try recovery |
| Primary verifier rejection, policy reason 6 | Flush and try recovery |
| Wrong source, policy or window fault, deadline expiry | Halt |
| Recovery failure or post-trial fault | Halt |
| Warm reset or external abort | Halt until the next cold reset |

The default 26-bit timer budgets 67,108,864 clock edges per attempt,
about 2.68 seconds at 25 MHz. It covers sensing, loading, protection
setup and verification. Size it for the platform. The timeout takes
priority on the final edge. Only an internal retry restarts the timer.
Use the [health watchdog](rot-health.md) for the later trial interval.

## Verification

Run `make test-rot-fallback` and `make formal-rot_fallback`. The
proof checks the default controller under arbitrary inputs after a
sampled cold reset. The unit test and formal coverage use a shorter
timer. They check the sequencing contract independently of the storage
technology, firmware and processor. The platform must supply a trusted
loader, fault isolation, a working recovery image and immutable metadata.

## Reset sweep

`make test-rot-powercut` integrates the managed policy adapter, A/B
storage, staging window and fallback supervisor. The [test bench](../tb/tb_rot_powercut.sv)
restarts with the retained arrays before the first write and after
each of 71 completed writes. It runs both A to B and B to A, reversing
the active policy bank too. All 144 cases reached the expected trial.

| Last durable write | Recovered floor | Source authorized for trial |
| --- | ---: | --- |
| None through 66 (invalidate length, 64 words, seal) | 3 | Original slot |
| 67–69 (inactive policy record) | 3 | Original slot |
| 70 (policy selector) | 5 | Independent recovery after version 3 rejection |
| 71 (firmware selector) | 5 | Newly preferred slot |

The test reads and checks every staged word, models the verifier's
decision and [platform diagnostics](rot-platform.md), and checks that restart writes neither array.
The protected backend must provide atomic selector replacement and
durable completion. These tests do not model torn physical cells,
erase-block sharing, retention loss or actual supply interruption.
