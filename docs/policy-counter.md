# OTP-backed firmware floor

[quarc_policy_counter](../rtl/rot/quarc_policy_counter.sv) is an optional
runtime backend for the [managed RoT](rot-managed.md) or combined boot
controller. It pairs the [SPI F-RAM banks](policy-fram.md) with a private,
append-only one-time programmable (OTP) log. The last occupied OTP slot
determines both the minimum firmware version and the active bank. A replay
of a previously valid lower floor fails even after two bank switches.

## Deployment

Compile `-f rtl/rot/quarc_policy_counter.f` alongside the chosen controller.
The file list already includes the media controller and SPI engine. Connect
the word port by name with opposite directions. Select runtime permanently
(`factory_i=0`, `init_start_i=0`). Use the F-RAM power sequencing, separate
memory reset `por_ni`, client resets and trusted access and programming
controls described in the [media contract](policy-nvm.md#macro-contract).
Never allow fallback to the legacy selector or a software-controlled OTP
interface. Isolate all other programming paths before runtime.

A separate trusted provisioning process must write and verify a Locked
bank A and the same nonzero initial floor in slot zero. Each 64-bit slot
holds the bitwise complement in its upper half and the floor in its lower
half. Blank slots read as zero. Each complete entry sets exactly 32 bits.
Only an unbroken strictly increasing prefix is accepted. Even slot indices
select A and odd indices select B. The F-RAM selector byte is never accessed.

The default four address bits provide 16 slots, including the initial
entry. Each increase consumes one slot regardless of version delta.
Same-floor confirmation consumes none. Size `SlotBits` (at least one)
for the supported update lifetime. Monitor `full_o` after boot. A full
device boots at its current floor and rejects further increases before
writing the inactive bank. Plan replacement before capacity runs out.

## OTP adapter

Use one clock. Hold `otp_quiet_i` high only when a new transaction can be
accepted and no old reply can arrive. Sample `otp_start_o` once per pulse,
capturing `otp_slot_o`, `otp_program_o` and the programming payload
`otp_data_o`. Drive a registered one-cycle `otp_done_i` on a later edge,
with `otp_data_i` valid for reads or after durable programming. Enforce
write-once, blank-only programming independently. Signal uncertain cells,
read faults, programming failures and loss of ownership on `otp_error_i`.
Keep errors asserted while unresolved. The adapter must drain accepted
operations across client resets. Budget the upstream drain timeout for a
full log scan and the selector timeout for programming plus re-sense.

| Interruption | Next boot |
| --- | --- |
| Inactive bank partially written or fully verified, OTP unchanged | Previous floor and bank |
| New OTP entry durable, acknowledgement lost | New floor and bank |
| Torn nonblank entry, gap, duplicate or decreasing floor | Halt |
| Selected bank differs from the exact Locked record for the protected floor | Halt |

The controller checks each staged word and its readback before accepting
the selector command. It acknowledges publication only after a separate
OTP read matches the requested record. Never infer a new protected floor
from an unauthenticated F-RAM snapshot. The upstream controller remains
responsible for signature, health and recovery authorization.

This profile protects the Locked firmware floor. Lifecycle retirement,
device identity, signing anchors and firmware authentication need their
own protected controls. Storage tampering can still deny service. Physical
OTP integrity, permanent factory isolation and power-loss behavior require
platform qualification.

## Verification

* `make test-policy-counter` connects the managed controller to the
  [SPI pin model and modeled OTP](../tb/tb_policy_fram.sv). It exercises
  both publication cuts, missing writes, old-image replay, skipped versions,
  same-version confirmation, damaged logs and capacity exhaustion.
* `make formal-policy_counter` checks a four-slot controller with arbitrary
  media replies. Properties cover inactive-bank writes, ordered append,
  monotonic updates, readback qualification and error isolation. Both bank
  directions are reachable. The proof abstracts the serial transport.
* `make policy-counter-ecp5` synthesizes and routes the default storage
  block out of context on ECP5-85K at 25 MHz. The result excludes the
  processor, managed client, physical OTP adapter, memory devices and
  board I/O timing. It does not generate a board bitstream.
