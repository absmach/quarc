# Combined boot controller

Compile `-f rtl/rot/quarc_rot_boot.f` with top
[quarc_rot_boot](../rtl/rot/quarc_rot_boot.sv). The file list includes
[managed policy](rot-managed.md), [SPI NOR](rot-nor.md), [A/B slots](rot-slots.md)
and an [immutable image window](rot-image.md). The default 64-word
window fits the 256-byte reference images. Set `AddrBits` for the
required capacity and check the physical implementation before use.
The window is inferred storage. Large images need an appropriate memory
implementation.

## Trust boundary

The platform owns protected policy NVM, credential checks, an independent
recovery source, an immutable verifier, execution protection and a
supervisor. The top has no CPU and no host-visible registers. Restrict
all control, identity, verdict and progress signals to their trusted
producers. In particular, `load_i`, `install_i`, `grant_i`, `recovery_i`
and `publish_i` must never be driven by the update payload producer.
Only the selected data stream may supply words. Isolate other flash
masters and enforce host and DMA permissions outside the block.

Use the same clock for all private ports. Sample cold reset at power-up.
Select factory or runtime before releasing reset. The managed policy
port owns the seven protected words independently of the SPI device.
Factory sessions expose only the existing provisioning interface.
A cold reset is required to change this ownership.

## Runtime sequence

1. Set `recovery_i` before the first active edge and hold it through the
   session. Set `grant_i` and `trust_valid_i` from independent hardware.
   For ordinary boot or installation, the controller senses the journal.
   For recovery, it keeps SPI deselected and accepts a protected stream.
2. Wait for `load_ready_o`, then pulse `load_i` for one edge. For boot,
   clear `install_i` and let the preferred slot load. For installation,
   assert `install_i` on that edge and provide the length in `words_i`.
   Recovery uses the same length and stream with `install_i` low.
   Hold each word and `last_i` until `valid_i && data_ready_o`.
3. Wait for `staged_o`. The loader is locked. The controller supplies
   the actual source and length. Bind trusted metadata to this source,
   length and expected digest. Complete execution protection and pulse
   `start_i` only at `start_ready_o` with a fresh attempt ID. The
   [verification and policy contract](rot.md) applies unchanged.
4. Use `read_i` with `fetch_i` low for verifier reads and high for
   application instruction fetches. Supply a full word offset. Only
   consume `data_o` with `valid_o`. A denied access returns no data.
   Trap it in the requesting master. Gate the immutable ROM, handoff
   path and application separately. Application execution requires
   both policy authorization and the staged image.
5. Supply a fresh [health result](rot-health.md). Before committing a
   release, require [independent recovery evidence](rot-recovery.md)
   and quiesce the host. A recovery session cannot commit or publish.
   For an installation, wait for `confirmed_o` and pulse `publish_i`
   once. Only `published_o` reports a verified journal switch.
6. On error, isolate the host and capture `failure_o` with the first
   fault. The policy reason can clear as the controller shuts down.
   Bound each wait externally. Sample abort or warm reset to end a
   session, drain replies and re-sense policy before retry. A privileged
   supervisor must choose fallback or repair and preserve independent
   recovery throughout. A new session cannot undo a physical write.

Revocation after load or changing recovery selection faults the session.
The window loses validity through reset. RAM contents are not scrubbed.
A fresh, complete load and length check prevent stale words being read.
The top does not implement a secret-memory wipe.

## Checks

`make test-rot-combined` runs the [integration fixture](../tb/tb_rot_combined.sv)
with the pin-level NOR model. It checks factory isolation, a wrong
verdict source, recovery revocation, every staged word, execution
permissions, a floor change from 3 to 5, journal publication and cold
boot, PMP loss and rejection of an obsolete release. This test supplies
modeled verification and health evidence.
