# Recovery evidence for a signed update

The optional [recovery module](../rtl/rot/quarc_rot_recovery.sv) connects a
second trusted verifier result to [Quarc RoT](rot.md). Compile
`rtl/rot/quarc_rot_recovery.f` alongside the policy list. The verifier
may be shared in time, provided the platform separates candidate and
recovery replies and flushes outstanding work across resets.

## Integration

1. Lock both storage regions against replacement. Pulse `start_i` on
   the same edge as an accepted policy start. Provide the same nonzero
   attempt number, candidate source, a different recovery source and the
   actual measured recovery digest. Source 3 is reserved. Use distinct
   protected storage regions even when their bytes are identical.
2. Keep the recovery source, measurement and `locked_i` stable until reset
   or abort. While `ready_o` is high, supply one `verdict_valid_i` pulse
   with the verifier's attempt, source, digest, authenticated version,
   signature result and signer authorization. The platform must check
   the target, extent, signer policy and bootability of the stored bytes.
   Use [the protected signer reader](rot-anchors.md) for revocation policy.
3. Connect `recovery_ok_o` and `recovery_version_o` to the corresponding
   policy inputs. The policy compares the version with the candidate at
   commit. Gate platform trust and execution on absence of `fault_o`.
   Combine this with the existing trust checks. Preserve independent
   write protection through publication and future boot. The module
   cannot reverse an already durable selector change.
4. Use the policy clock, resets and abort. A stale, duplicate or mismatched
   verdict, changed measurement or lost lock invalidates the session.
   Reset or abort before a fresh attempt. Bound waits externally.

## Verification boundary

`make formal-rot_recovery` checks entry into an approved state, version
retention, isolation and sticky faults. The proof assumes a reset edge.
It does not authenticate the verifier or validate physical independence.

The full repository's `make test-rot-update` runs the [reference ROM](rot-rom.md)
in emulation. The RTL fixture replays two sets of private response stores
for the same attempt. Both use a synthetic signed version-5 image and key,
with independent source indices 0 and 2. A simulated health pulse permits
publication through the [NVM port](policy-nvm.md). Cold recovery must load
floor 5. A corrupted recovery signature, stale attempt, wrong source,
changed digest, insufficient recovery version or loss of the lock must
leave floor 3 unchanged. The stale and metadata cases modify replies in
the fixture. The corrupted signature goes through the actual ROM.

This example supplies trusted master identity, source isolation, key policy
and health. It performs no image installation, execution or physical
programming. A product still needs a protected loader and a recovery path
that remains usable after power loss.
