# Managed RoT policy port

Compile `rtl/rot/quarc_rot_managed.f` alone with top
[quarc_rot_managed](../rtl/rot/quarc_rot_managed.sv). It contains
[the policy core](rot.md), [the runtime adapter and factory initializer](policy-nvm.md).
A single protected 32-bit word port replaces the exposed policy banks.
The underlying storage and signing identities remain platform resources.

## Ownership

1. Sample `cold_ni` low for at least one rising edge with power and clock
   stable. Flush external replies. On the first edge with both resets
   released and `abort_i` low, the supervisor selects the owner using
   `factory_i`. Keep that selection stable until the next cold reset,
   including through warm reset and abort. Keep `init_start_i` low until
   the factory client reports ready.
2. Runtime uses `factory_i=0`. Keep the initialization request low.
   The adapter drains outstanding replies, reads the protected selector
   and verifies the selected record. Apply the normal verifier, trust,
   isolation, health and recovery contracts. The policy core permits
   execution only in Locked state.
3. Factory uses `factory_i=1`. Assert `factory_grant_i`, `eligible_i`
   and `isolated_i` before selection and hold them until cold reset.
   Supply the authenticated initial floor on `init_floor_i` and pulse
   `init_start_i` on `init_ready_o`. Hold the floor through `init_done_o`.
   Use independent permanent eligibility controls. Blank media cannot
   authorize provisioning. The first record is Manufacturing. A separate
   authorized lifecycle process must provision and lock the device.
4. The owner cannot switch through warm reset or abort. A changed
   selection, lost factory authority or initialization pulse outside
   factory ownership blocks access and latches a halt until cold reset.
   Reset or abort both clients before retrying a storage protocol failure.
   Inspect `fault_o` for ownership or storage faults and `failure_o` for
   policy rejection. Keep external execution and writes isolated on reset
   and fault. A reset cannot undo a write already accepted by the medium.

Use the same seven-word map, atomic selector, timeout and drain rules as
the [protected adapter](policy-nvm.md). Supply `done_i` per word and
`idle_i` only when abandoned transactions can no longer respond. Both
clients share `MinimumVersion` and `TimeoutBits`. The external controller
must guarantee exclusive access, durable completion and replay protection.

## Verification

Run `make test-rot-managed` for the [retained-word simulation](../tb/tb_rot_managed.sv).
The fixture interrupts initial programming, resumes a partial record,
rejects Manufacturing execution, supplies a separate Locked record and
raises the floor from 7 to 9. It checks cold recovery, version rejection,
lost authority, wrong-owner requests, warm reset, abort and storage error.
It supplies synthetic verifier, health and recovery decisions.

Run `make formal-rot_managed` to prove ownership retention, mutual
exclusion, fault isolation, address bounds and authorization of writes
with a four-bit timer and a sampled cold reset. Coverage reaches
factory completion, runtime ROM authorization and an ownership halt.
The component proofs cover the storage protocols separately. No proof
here authenticates the external eligibility input or physical storage.

The full repository also has a mapped simulation with one fault at a
time on the eight Locked lifecycle bits. The [ASIC evaluation](rot-managed-asic.md)
describes the physical scope and how to reproduce it.
