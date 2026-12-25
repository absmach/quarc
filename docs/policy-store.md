# Lifecycle and rollback storage

The SoC uses `rtl/policy_store.sv` to retain the lifecycle and firmware
version floor together. The ULX3S top models the banks and selector with
FPGA registers outside the warm reset domain. Power loss or reconfiguration
restores the factory record. The board has no protected storage adapter.

The [boot guard](boot.md) waits for a valid record before measuring ROM.
Ibex can run in trial mode to configure PMP. Access to the private KEM,
sessions and CPU TRNG requires a confirmed boot and matching lifecycle.
The data bus stalls while the controller commits a record. A storage fault
lights LED 2, holds Ibex in reset and blocks key access.

## Storage contract

Two independently writable banks each contain a 34-bit record and its
bitwise complement. Bits 33–32 hold the lifecycle and bits 31–0 hold the
nonzero floor. A separate two-bit selector identifies the active bank.
Factory provisioning initializes bank 0 to Manufacturing and the minimum
version, with selector `10`. Selector `01` selects bank 1. Blank storage,
invalid selector codes, complement mismatches and floors below the
configured minimum cause a halt. The controller never initializes a
blank device or falls back to an older bank.

Storage must protect both banks and the selector against replacement,
replay and unauthorized programming. A write to one bank must leave the
other and the selector intact. The selector must change atomically.
The controller holds each programming request until `program_ack`.
Keep the current sense values stable through acknowledgement and supply
durable readback by the next edge. The standalone FPGA ties acknowledgement
high for single-cycle writes. The [RoT profile](rot.md) exposes the handshake
and gates access on storage validity and errors. Complement checks detect single-bit errors. They provide no
authentication. The banks contain no device secrets.

## Transaction and reset behavior

Only a trusted controller may submit a one-cycle request while `ready`
is high. It must authenticate transitions, check root and slot readiness,
quiesce clients, and supply the version captured by boot verification.
The store checks lifecycle ordering and version monotonicity. Concurrent
requests are denied. Confirmation at the current floor avoids a write.

The controller writes the inactive bank and verifies the entire record
before switching the selector. It verifies selection and data again before
asserting `done`. Keep clients blocked until `ready` and check the recovered
policy on every reset, including resets before acknowledgement.

| Interruption | Recovery |
| --- | --- |
| Before the selector changes, including a torn bank write | Previous committed record |
| After the selector changes, including a lost acknowledgement | New committed record |
| Invalid selector or damaged selected record | Halt and withhold access |

The bus sends a lifecycle request only after the hardware authorization
checks. The lifecycle FSM adopts a higher state when the store completes
publication or during recovery. RMA blocks access throughout publication
and scrubbing. The bus signals completion only after a fresh private KEM
wipe acknowledgement. Reset in RMA requires another wipe. The board ties
the provisioning grants low until an authenticated source is available.

## Verification

Run `make test-policy-store` and `make test-policy-store SIM=icarus`.
The bench resets at five transaction boundaries in each bank direction,
injects a torn write and a lost selector write, and checks invalid records,
downgrades and RMA recovery.

`make formal-policy_store` proves that neither committed field decreases
under arbitrary resets, acknowledgement delays and inactive-bank write data,
starting with the factory record. It checks the original request against
each publication, isolation of the active bank and gating of recovered
outputs. It checks that programming requests remain stable until acknowledged
or reset. Coverage reaches a delayed bank and selector write, Locked state
and a raised floor with a ready store.
Run `make test-policy-soc` to boot the banner ROM with a version-two pin
on a Locked device at floor one. The bench interrupts confirmation before
and after publication, retries the boot and checks corrupt storage handling.
`make test-mlkem-soc` exercises lifecycle publication and RMA through Ibex.

The proof assumes the retained storage contract above. Physical cold boot,
device provisioning and storage tamper resistance remain unverified.

`make formal-boot_policy` checks the top-level storage and rollback wiring
with arbitrary resets. The proof abstracts the ROM verdict, the captured
version and the bus. It assumes the bus issues confirmations only during
a ready trial and lifecycle requests only after confirmation. It checks
that boot never runs below the selected floor and that confirmation
requires publication of the measured version. Coverage reaches both a
version upgrade and rejection of an older image after an upgrade.
