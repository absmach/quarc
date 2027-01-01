# SPI F-RAM policy storage for evaluation

The optional [FM25V02A backend](../rtl/rot/quarc_policy_fram.sv) implements
the [private media interface](policy-nvm.md#private-media-controller).
It uses a dedicated SPI bus independent of firmware NOR. Keep the memory
and wiring inside a trusted boundary. An external device can be replaced
or replayed. A valid older image can lower the restored floor. Production
use requires independently protected freshness and access controls.

The [OTP counter profile](policy-counter.md) replaces the external selector
with an independent floor log for Locked runtime.

## Integration

Compile `rtl/rot/quarc_policy_fram.f` and `rtl/rot/quarc_policy_media.f`
alongside the managed or combined boot file list. Connect the media
controller's start, program, index and code outputs to the F-RAM backend.
Return quiet, complete, fault and code. Use one clock. At 25 MHz the
master generates 12.5 MHz mode-0 SCK. Chip select stays high for at
least four clocks between commands, 80 ns at 50 MHz. The device needs 40 ns,
or 60 ns below 2.7 V. Check board delays and pad timing before use. Keep HOLD and WP high and CS pulled high during power-up.
Reserve the device for this controller and use the all-zero nonvolatile
status configuration. No status programming or sleep commands are issued.

Follow the [FM25V02A datasheet](https://www.infineon.com/assets/row/public/documents/10/49/infineon-fm25v02a-256-kbit-32k-8-serial-spi-f-ram-datasheet-en.pdf)
for supply ramps, timing and interface limits. A supervisor must hold
`por_ni` low across at least one rising edge and until at least 250 µs after
VDD reaches its operating minimum (6,250 cycles at 25 MHz). Hold the
clients in reset throughout power loss and this delay. Release resets
synchronously. Keep the memory engine clocked and powered through client
cold reset, warm reset and abort so accepted transfers can finish.
A memory fault requires supervisor recovery and a fresh power-domain reset.

On startup the backend disables writes and checks status before reporting
quiet. Each program issues write enable, checks status for WEL alone,
writes the selected bytes, checks that status returned to zero and reads
the entire transfer back before completion. Retain the upstream timeout
and independent publication checks. An interrupted write may be durable
even when the check never finished.

## Byte layout

| Byte addresses (hex) | Contents |
| --- | --- |
| 0000, 0008, 0010 | Bank A words 0–2 |
| 0018, 0020, 0028 | Bank B words 3–5 |
| 0030 | Single-byte selector |

Each bank word occupies six bytes, MSB first, with six high padding bits
set to one above the 42-bit code. Leave the two following bytes unused.
Initialize all allocated bytes to FF under independent factory authority
before first provisioning. Never clear a deployed device to resume a job.

The selector encodes logical 2 as A5, logical 1 as 5A and blank as FF.
The backend validates the full logical code before writing and reconstructs
it on read. Other byte values halt. The minimum distance between these
three tokens is four bits. This mapping confines publication to a single
byte, the device's write unit. A torn inactive word is ignored on runtime
boot. A malformed partial factory record requires supervised recovery.

## Evidence and remaining work

Run `make test-policy-fram` for the [pin-level simulation](../tb/tb_policy_fram.sv).
The managed RoT initializes Manufacturing, rejects execution and loads a
separately supplied Locked fixture. Tests cut power at seven byte boundaries
per inactive word and nine bit boundaries around selector publication.
The model retains each byte on its eighth rising edge. It checks both
publication directions, warm reset during selection, rollback refusal,
write-enable denial, lost writes, bad padding and invalid selectors.
Verifier, health and recovery inputs are synthetic.

Hardware qualification still requires measured power cuts around the
last clock edge, supply and timing margin checks, retention and endurance
budgets across temperature, and replay-resistant storage. Count reads,
including repeated boots and readback, in the access budget.
