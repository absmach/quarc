# A/B firmware storage

Compile `rtl/rot/quarc_rot_slots.f` and `rtl/rot/quarc_rot_image.f`.
Use the same clock, resets, abort, grant and capacity for both blocks.
[The fixture](../tb/tb_rot_slots.sv) shows the direct stream connection.
A privileged supervisor controls one operation per reset or abort.

## Logical word port

With C = 2^AddrBits words (default 4096, use 1–29 address bits), address
zero holds a protected atomic preference, 1 for A or 2 for B. A starts at
word 1 and B at C+2. Each contains a length word followed by up to C full
words. Zero length marks an incomplete slot. Provision the initial selector
and bootable slot externally. Source IDs for A and B are 0 and 1.

Hold off `idle_i` after reset until old transactions have settled. Respond
to each `req_o` with `done_i` and read data or signal `error_i`. Adjacent
requests can transfer on consecutive edges. Complete writes only after
durability. Isolate both regions against other writers and replay. The
backend must preserve the preferred slot on interrupted writes, including
erase operations, and recover the old or new selector after a torn switch.
The optional [flash adapter](rot-platform.md) sequences bank erase and
programming. The backend still supplies wear management and atomic metadata.
The supervisor supplies deadlines, drains on abort and stops execution
on any fault. Dropping a request cannot cancel an accepted physical write.

## Protocol

1. After a sampled cold reset, wait for `ready_o`. Pulse `start_i` with
   `grant_i` held through the session. For normal boot use `install_i=0`.
   The preferred slot streams into a fresh [window](rot-image.md).
2. To install, use `install_i=1` and a bounded nonzero `words_i`. The
   controller clears the inactive length, accepts words in order on
   `ready_data_o && valid_i` with `last_i` exactly on the final beat,
   then writes the length and reloads the candidate from storage.
3. At `staged_o`, authenticate the exact locked bytes under [RoT](rot.md),
   including target, digest, length, signer and floor. Staging alone proves
   no authenticity. A dropped or corrupted data write must be detected by
   this verification. Keep the untrusted writer isolated from all controls.
4. For installation only, pulse `publish_i` after policy confirmation.
   Supply trusted `confirmed_i` and `confirmed_source_i` for this same
   locked attempt through selector readback. The supervisor must exclude
   stale confirmations, including ones with the same source. Only
   `published_o` reports a verified switch. Reauthenticate on every boot.

A power cut after a floor increase and before selector publication can
leave the preferred firmware below the floor. Keep an independent
[recovery source](rot-recovery.md) eligible at the new floor. The platform
must invoke it on failure, including a corrupt selector. The optional
[fallback sequencer](rot-fallback.md) handles this retry. Never lower the
floor to recover. Protect the only eligible copy before retrying installation.

## Evidence

`make test-rot-slots` uses retained words with delayed transfers and a
real four-word image window. It interrupts both installation directions
at 41 positions each, reboots, checks the selected bytes and exercises
invalid lengths, framing, grant loss, selector encoding, missing or wrong
confirmation and a dropped selector write. `make formal-rot_slots` checks
write bounds, publication gating and readback sequencing at that depth.
The fixture models confirmation and durable writes. It does not model
physical power failure, automatic fallback or firmware execution.
