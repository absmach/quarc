# Quarc IP release plan

The active milestone is SE integration, using the
[RoT draft.2 handoff](rot-package.md#board-independent-baseline-and-hardware-handoff)
and [Crypto v0.1 evaluation baseline](crypto-baseline.md).
Develop firmware and host software alongside the SE interfaces.
Track physical qualification separately for each product.

These are proposed engineering milestones. A version here is a target,
not a published release or a certification claim. Track delivered work
in the [roadmap](roadmap.md) and current packages in the [IP family
strategy](ip-family.md). Keep SystemVerilog as the shared implementation
and keep host processor, board and technology bindings outside the
CPU-independent RoT package.

## A · RoT v0.2 — Authenticated boot

Build one reference path from cold reset through confirmed execution.
Ibex is the reference host. Other hosts implement the same [contract](rot.md).

1. Recover the lifecycle and version floor from protected policy storage.
   Stage the preferred A/B image into the bounded window and lock it.
2. Authenticate the bytes that will execute. Bind the verdict to the
   attempt, source, digest, signing authority and permitted version.
3. Enforce the memory map at handoff. Demonstrate actual application
   execution, denial of verifier resources and withdrawal of execution
   on reset or fault. Exercise real PMP setup and lock readback.
4. Require independent health evidence and an eligible recovery image
   before advancing the floor. Confirm the candidate before publishing
   its slot. Exercise cold restart at each write boundary, including the
   gap between floor advancement and slot publication.
5. Reject stale replies, modified firmware, revoked or unauthorized
   signers, rollback and corrupt selectors. Bound stalled transactions.
   Recover only to authenticated code eligible at the retained floor.

Exit with a reproducible integrated simulation, negative tests and
formal checks of the authorization and update invariants. Label every
modeled platform input. Keep physical power-loss claims for hardware tests.

## B · RoT v0.3 — Persistence and provisioning

Define technology-independent one-time programmable and rewritable
storage contracts, including atomicity, busy, error and reset behavior.
Bind the device root, signer authorization, retirement and irreversible
lifecycle transitions to a trusted factory process. Select real macros
and validate their retention, endurance and interruption assumptions.
Require power-cut recovery evidence and rejection of factory re-entry.

## C · RoT v0.4 — Expanded physical implementation

Integrate the storage controllers, selected macros, signing authority
and verifier into a reference physical build. Report area and timing
separately for the reusable core and the complete integration. Retain
25 MHz, five cell corners, extracted timing, equivalence, DRC and LVS.
Qualify wiring corners, variation, power, clock, reset and test modes.

For **RoT v1.0**, freeze the integration contract, publish versioned
artifacts and reproducible evidence, and review the threat model,
integration assumptions and residual risks against a defined target.

## D · Crypto v1.0 — Cryptographic subsystem

Complete the [Crypto requirements](crypto-first.md#required-capabilities-and-ownership),
including ML-DSA-65 verification, signing and key generation, entropy
and DRBG qualification, persistent keys, AES-256-GCM, X25519 and
authenticated session services. Verify the
mailbox, isolation and zeroization under reset and faults. Characterize
area, timing and power for the complete Crypto configuration.

## E · SE v1.0 — Standalone secure element

Integrate private compute and memory, authenticated host transport,
device identity and attestation. Validate physical countermeasures,
provisioning and recovery on hardware. Review full-chip floorplanning,
pad ring, test access, signoff and shuttle readiness separately from
block-level results. Record silicon evidence before product qualification.
