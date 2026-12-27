# Volatile image staging and fetch control

The optional [image window](../rtl/rot/quarc_rot_image.sv) is a private,
single-clock RAM for one candidate. Compile `rtl/rot/quarc_rot_image.f`
alongside [the policy core](rot.md). No platform bus, firmware format or
signature algorithm is required by the window. It defaults to 4,096
32-bit words. Set `AddrBits` to the log2 of the physical word capacity
and keep the power-of-two depth representable as a positive integer.

## Loading

Use the same clock, resets and abort as the policy controller. Start from
a sampled reset. A trusted supervisor holds `load_grant_i` and pulses
`start_i` for one edge with the candidate source (0–2) and exact nonzero
word count. These fields are captured once. The first data transfer is
on a subsequent edge with `ready_o && valid_i`. Supply complete words
in order and assert `last_i` exactly on the final transfer. No address
is accepted from the writer. A second start during loading, invalid
metadata, lost grant, application enable during loading or incorrect
framing latches a fault. A supervisor must time out stalled loads.

The last accepted word seals the window until reset or abort. Further
loader requests are ignored. `locked_o` means the content and bounds are
fixed. It confers no execution authority. Bind `source_o` and `words_o`
to the verifier snapshot and check the signed extent and target. Combine
the window lock with the platform's mapping and isolation guarantees for
`ram_locked_i`. Lock every other path to the execution region, including
DMA and debug. Use an authenticated verifier over these exact RAM bytes.

## Reading

Drive `rom_enable_i` and `app_enable_i` from the RoT. Present a full
32-bit word offset at `offset_i` and pulse `read_i`. The external address
decoder must validate the base, alignment and entire access before
conversion. A trusted arbiter supplies `fetch_i` from master identity.
The verifier uses zero and application instruction fetch uses one.
Only the matching exclusive enable permits a read. Both enables high
or both low deny access. An invalid request raises `error_o` in the
request cycle. Accepted reads produce `valid_o` and data in the following
cycle while the same permission remains active. Revocation suppresses
the response. Flush pending requests and prefetch state at every handoff.

Reset or abort immediately blocks responses and must be sampled for at
least one edge. It discards the length and lock. RAM is not scrubbed.
A shorter reload cannot expose the previous tail through this interface.
Use only for nonsecret firmware. The platform supplies durable installation,
a separate recovery image, authenticated source selection, PC transfer
and any instruction cache invalidation.

## Evidence

`make test-rot-image` checks the default capacity, invalid lengths,
framing errors, lock persistence, out-of-range offsets, handoff and
interrupted loads. `make formal-rot_image` tracks an arbitrary word through
a four-word instance under unconstrained requests after reset. It checks
that each locked word came from this load, data remains unchanged and
returned words match the stream with authorization in both cycles.

The full repository's [Ibex ROM test](rot-rom.md) uses the same RAM
for verifier reads and a simulated fetch after trial approval. The test
supplies a reference digest and trusted lock inputs. It does not jump
to the synthetic test payload.
