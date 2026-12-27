# Protected policy NVM word port

The optional [SystemVerilog adapter](../rtl/rot/quarc_policy_nvm.sv)
connects the [RoT](rot.md) policy interface to a private 32-bit memory
controller. Use both `rtl/rot/quarc_rot_v1.f` and
`rtl/rot/quarc_policy_nvm.f`. The [integration test](../tb/tb_policy_nvm.sv)
shows the wiring. Use the same clock, cold reset, run reset and abort for
both modules. This interface is separate from signing-anchor storage.

The platform must provide nonvolatile storage protected against replacement,
rollback and unauthorized access. The adapter assumes exclusive ownership,
stable contents between writes and an atomic selector word. It cannot
detect replay of a complete old record. The current FPGA image still uses
volatile registers. No physical NVM or erase algorithm is included.

## Layout and provisioning

Addresses are word indices. All unused bits must be zero on programmed
words. Each bank holds the [policy record](policy-store.md) in ascending
word order. Provision through a trusted factory path before first boot.

| Word | Meaning |
| --- | --- |
| 0, 3 | Bank 0 or 1 bits 31–0, the nonzero firmware floor |
| 1, 4 | Bits 63–32, the lifecycle in bits 1–0 and low 30 complement bits above it |
| 2, 5 | Bits 67–64 in the low nibble, including the complemented lifecycle |
| 6 | Atomic selector. Value 2 selects bank 0, value 1 selects bank 1 |

The selector must occupy an independent programming unit. An erase or
partial write of either bank must preserve both the selector and the other
bank. Blank or invalid selection halts recovery. The adapter only reads
the selected bank on reset, so a torn inactive bank does not prevent boot.
Unused shadow outputs reset to zero. The policy core checks the minimum
floor and the embedded profile requires Locked lifecycle.

## Backend contract

* Sample all signals on rising edges. Hold reset or abort across at least
  one edge. The backend must drain or cancel older work before raising
  `idle_i`. After reset the adapter waits for idle with `done_i` low.
  A completed but unacknowledged write is recovered from the media.
* `req_o` presents a word transaction. `write_o` selects programming.
  Hold off completion until `rdata_i` is correct for a read or a write is
  durable. Sample `done_i` once per completed word. The next cycle can
  present a different word without lowering `req_o`. Never repeat a write
  while waiting. Ignore address and data outside a request.
* Drive `error_i` from a registered source on backend faults, including
  loss of integrity or ownership. This immediately blocks access. It must
  be independent of the current request. A stray completion after drain,
  failed readback or timeout also latches failure until reset or abort.
  Allow fewer than 2^TimeoutBits cycles per drain or word. The default
  is 20 bits, about 42 ms at 25 MHz. Set the width for the actual medium.
* An update writes three inactive words, then reads all three back before
  acknowledging the bank. The old shadow remains visible through that edge.
  Only a matching selector request can then publish the verified record.
  A final read checks the selector before acknowledging it. Reset before
  atomic selection keeps the previous policy. Reset afterward loads the new
  policy even if confirmation was interrupted. Do not retry from cached
  state after a failure.

## Evidence

`make test-policy-nvm` drives the real RoT with a retained array and synthetic
verifier signals. It checks both bank directions at nine interruption points,
rollback refusal, same-version wear avoidance, stale completions, a torn
word, lost acknowledgement, failed selector programming, corruption, backend
errors and timeout. `make formal-policy_nvm` checks inactive-bank targeting,
selector ordering, acknowledgement qualification, reset isolation, transfer
stability and sticky errors with a reduced four-bit timer. Coverage reaches
both publication directions. These checks do not qualify physical storage.

## Factory initialization

The separate [factory initializer](../rtl/rot/quarc_policy_init.sv) uses
`rtl/rot/quarc_policy_init.f`. Its default backend protocol is the same
word port, with `complete_i` as the per-word reply and `done_o` as job
completion. The factory supervisor must provide exclusive ownership while
the runtime adapter and all execution and debug clients are isolated.
Neither module arbitrates the physical port.

* Assert `eligible_i` from independent, permanent factory eligibility
  controls. Never infer eligibility from blank media. Assert
  `factory_grant_i` only for an authenticated device-bound job and
  `isolated_i` only after isolation is established. Keep all three and
  `floor_i` stable through completion. Keep the authenticated job across
  interruptions. The floor must be nonzero, at least `MinimumVersion`
  and below 0xffffffff, which denotes an erased word here.
* After reset, drain outstanding work and pulse `start_i` once on
  `ready_o`. The initializer reads all seven words. It accepts only an
  exact prefix of bank 0's Manufacturing record followed by erased words.
  Bank 1 and the selector must be erased. Any existing selector, including
  a valid one, prevents reinitialization. Uncertain cells must raise
  `error_i` even if they appear erased.
* Missing words are programmed in order. All three are read back before
  the atomic selector is written and verified. Success is a one-cycle
  pulse. After success or a lost selector acknowledgement, independently
  re-sense policy with the runtime adapter. Check Manufacturing and the
  approved floor before [signing-anchor provisioning](rot-provision.md).
  Permanently retire initialization authority under factory control.
  Manufacturing never enables application execution on the embedded RoT.

`make test-policy-init` checks each resumable prefix, already committed
media, unexpected words, changed jobs, lost grants, bad readback, timeout,
abort and cold handoff to the actual adapter and policy store.
`make formal-policy_init` checks authority gating, word bounds, publication
ordering, completion and sticky faults with a four-bit timer.

## Private media controller

Add `-f rtl/rot/quarc_policy_media.f` to instantiate
[quarc_policy_media](../rtl/rot/quarc_policy_media.sv) alongside the
[managed RoT](rot-managed.md) or combined boot controller. Connect the
eight word-port signals by name with opposite directions. Share the
clock, both resets and abort. The controller adds no CPU or bus access.
Existing word-port implementations can omit it.

See the [SPI F-RAM reference backend](policy-fram.md) for a concrete
implementation and its physical security limits.

### Macro contract

* Supply registered, request-independent inputs. Hold `access_i` high for
  exclusive ownership throughout operation. Assert `program_i` from trusted
  write authorization before a write request through its reply. Keep the
  managed owner's factory and lifecycle checks in place. The controller
  enforces the word range and selector encoding. The upstream clients
  enforce inactive-bank targeting and publication order.
* On a rising edge with `start_o` high, capture `index_o`, `program_o` and
  (for programming) `code_o`. The pulse is the acceptance event. Assert
  `quiet_i` only when ready to accept and all previous work has drained.
  Pulse `complete_i` for one cycle on a later edge with valid `code_i`
  for a read or after durable programming. Budget for drain and the extra
  registered reply within the upstream timeout.
* Raise `fault_i` on media faults, including uncertain erased cells. Hold
  unresolved faults across reset. Access loss, protocol violations and
  detected corruption latch failure until reset or abort. An accepted
  write can finish after authority loss or reset. Keep the macro powered
  through completion or guarantee independent power-loss recovery. After
  reset the controller discards old completions until quiet.
* Provide seven independently rewritable 42-bit units. The entire selector
  codeword must be atomic. Never erase adjacent units to rewrite a word.
  A technology wrapper must handle any wider physical granule. The
  controller cannot prevent substitution of an older valid same-address
  word or detect wholesale erasure. Physical access control, replay
  protection and permanent retirement of factory authority remain required.

### Physical encoding

Bits 31–0 carry data and 34–32 carry the word index. Compute six Hamming
check bits over the inverted 35-bit payload. Assign payload bits from
least significant upward to non-power-of-two positions 1 through 41.
XOR the position numbers of set bits to obtain the six-bit check value.
Append even parity across those 41 bits and invert the entire result
for storage. Bits 40–35 hold the inverted check value and bit 41 holds
inverted overall parity. Selector values 1 and 2 encode as
`0x21e00000001` and `0x22e00000002`. Only the all-ones erased codeword
may use tag 7. It reads as `0xffffffff`. Reject mismatches without
correction. This code detects accidental corruption and provides no
cryptographic authentication.

Run `make test-policy-media` for [simulation](../tb/tb_policy_media.sv)
with the factory and runtime adapters, a delayed retained array, interrupted
bank and selector writes, denied commands, address substitution and all
903 one- and two-bit corruptions of selector 1. Run
`make formal-policy_media` for command gating, drain entry, sticky failure
and reply qualification. Neither check models a physical NVM process.
