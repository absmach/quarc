# Returning from recovery to normal boot

The optional [repair controller](../rtl/rot/quarc_rot_repair.sv) hands a
healthy, authenticated recovery session to the regular [A/B installer](rot-slots.md).
Compile `-f rtl/rot/quarc_rot_repair.f` alongside the [fallback
supervisor](rot-fallback.md). It requires a separate, protected recovery
source outside both writable slots. No processor is required by the RTL.

## Authority and isolation

1. Cold boot through fallback. Wait for source 2 to pass the normal
   verifier and [independent health check](rot-health.md). The supervisor
   supplies the active source, attempt and policy healthy signal. Sample
   a one-cycle privileged request with that same attempt ID. Do not
   expose the request, grant or protection status to application writes.
2. Assert `protected_i` only if the independent recovery image, metadata
   and signing authority will remain available across erasure, reset
   and power loss. Keep it and `grant_i` asserted throughout the repair,
   including publication readback. The controller cannot validate the
   physical independence of storage.
3. When `session_o` rises, disconnect fallback. Route `flush_o` to the
   execution host, image window, verifier, policy, health monitor and
   storage clients. Preserve the policy's attempt history and the repair
   controller itself. Wait for outstanding transactions to drain using
   each client's idle protocol. The new ID is the recovery attempt plus
   one. Zero, overflow and mismatched tags fail.
4. Only `install_o` permits installation during a repair session. Route
   the raw slot response through `slot_rdata_o`. The first completed
   transaction must read word zero. If the selector is valid, preserve
   the indicated slot and install into the other. If invalid, present
   A as reserved for that read, so the installer targets B. This choice
   preserves A without writing a provisional selector. All later reads,
   including selector readback, return the actual stored data.
5. Authenticate the staged release and the independent recovery image
   again for the new attempt. Require fresh health approval, the normal
   policy commit and source-bound confirmation before publishing. The
   policy and slot controllers enforce those checks. Connect `published_i`
   directly to the slot controller's readback-qualified result. A release
   at the current floor requires no policy write. A higher version also
   requires eligible recovery at that higher floor.
6. On `done_o`, cold boot the selected slot with a fresh verification.
   On any downstream failure, abort and isolate the clients. Neither
   completion nor failure permits another repair until cold reset.

The default 27-bit timer covers initial sensing through publication.
At 25 MHz the budget is approximately 5.37 seconds. Size it for worst-case
storage latency, two verifications and health checks. The final counter
value, loss of grant or protection, and repeated requests fail closed.
A request cannot cancel an already accepted physical write.

## Verification

- `make test-rot-repair` tests admission, stale requests, one-time selector
  substitution, readback visibility, revocation and timeout.
- `make formal-rot_repair` checks entry from a matching healthy recovery,
  retention of the session, isolation and readback behavior. Proof uses
  the default width. Coverage shortens the timer to three bits.
- `make test-rot-powercut` includes 204 repair restarts. For A preferred,
  B preferred and a corrupt selector, reset before the first write and
  after each of 67 acknowledged writes. These comprise invalidation,
  64 data words, sealing and selector publication. Until publication,
  recovery must still run at floor 5. After publication the replacement
  must run at floor 5. The fixture checks the staged words and models
  the verifier and health responses. Three additional cases acknowledge
  and discard the selector write. Each must fault on readback and boot
  recovery again after reset. Physical power loss remains untested.
