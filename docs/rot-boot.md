# Signed trial boot on Ibex

The [simulation](../tb/tb_rot_boot.sv) connects [managed policy](rot-managed.md),
[A/B staging](rot-slots.md), the [locked window](rot-image.md) and the
[RV32IMC verifier](rot-rom.md) on one Ibex. It tests the first execution
handoff in [RoT v0.2](release-plan.md). The fixture stays outside the
processor-independent RTL package and the standalone board image.

## Reproduce

Install the [live ROM prerequisites](rot-rom.md#run-the-example) and run
`make -j1 test-rot-boot` from the repository root. For installation and confirmation,
run `make -j1 test-rot-confirm`. For cold boot and fallback, run
`make -j1 test-rot-restore`. For repair from recovery, run
`make -j1 test-rot-repair-boot`. To run the recovery path over SPI, use
`make -j1 test-rot-nor-boot`. To test the combined ASIC top with the
same SPI scenario, run `make -j1 test-rot-combined-boot`. For the combined
controller with an OTP-backed policy floor, run `make -j1 test-rot-otp-boot`.
These targets build the
Rust verifier, generate the signed test inputs and compile the Ibex
simulation with Verilator. They need no signing secrets. The public keys
and signatures in the [vector generator](../tb/test_rot_rom.py) are for
256-byte test images only.

## Trial-only handoff

1. Read the Locked lifecycle record and version floor through the
   seven-word policy port. Read the preferred slot through a separate
   logical port. The other slot has an invalid length to expose accidental
   selection. Wait for staging and the image lock before starting.
2. Boot the [handoff entry](../fw/rot-rom/src/handoff.S) at `0x10000080`.
   It programs PMP, enables machine mode lockdown and whitelist policy,
   reads back all active addresses, all configuration words and
   `mseccfg`, then acknowledges setup at `0x40000100`. A mismatch
   branches to the ROM halt loop. Only the handoff build uses this entry.
3. The [fixture](../tb/rot_rom_cpu.sv) independently compares the live
   Ibex CSR outputs with the expected map. Both the acknowledgment and
   that comparison are required for `pmp_locked_i`. The managed RoT can
   then start verification. The ROM hashes the locked bytes, checks the
   Ed25519 signature and writes the private verdict. The RoT checks the
   attempt, source, digest and version floor.
4. On success, stay on the same core without reset. The final ROM code
   wipes all 4,096 scratch words, clears the integer registers and uses
   `mret` to enter user mode. The test checks the ordered zero stores
   before the first application fetch at `0x30020080`. The read and
   execute aliases refer to the same locked image window.
5. The signed program writes `0x51` to the simulation monitor, then
   tries to load private scratch. Require a user-mode PMP denial inside
   Ibex and no external read request. Inject loss of the protection
   signal and check that restoring it cannot resume execution.

## Reference host memory map

| Base | Size | Machine mode | User mode | Function |
| --- | ---: | --- | --- | --- |
| `0x10000000` | 32 KiB | RX | Denied | Immutable ROM |
| `0x20000000` | 16 KiB | RW | Denied | Verifier scratch |
| `0x30000000` | 256 B | R | Denied | Snapshot |
| `0x30010000` | 16 KiB | R | Denied | Locked bytes for verification |
| `0x40000000` | 512 B | RW | Denied | Response and setup registers |
| `0x30020000` | 256 B | Denied | X | Signed test image |
| `0x30030000` | 256 B | R | Denied | Recovery metadata |
| `0x30040000` | 16 KiB | R | Denied | Recovery read window |
| `0x50000000` | 8 B | Denied | RW | Test monitor |

PMP defines upper bounds. The bus accepts only defined transactions.
With `mseccfg.MML` set, the seven machine entries have the lock bit set
and the two user entries have it clear. User code cannot change PMP
CSRs. The monitor continues checking both user entries because privileged
code could change them. The other seven entries are locked off.
`mseccfg.MMWP` denies unmatched accesses. Rule lock bypass is clear.

## Simulation results

All five cases passed in the integrated Ibex simulation. Both successful
boots completed the scratch wipe before the first application fetch.
When the supervisor injects a protection fault, it stops the CPU in
the same cycle that the window drops any pending fetch response.

| Preferred slot | Case | Observed result |
| --- | --- | --- |
| A | Version 5, floor 3 | Monitor store, denied read, revocation |
| B | Corrupt signature | No application fetch |
| A | One changed bit in the second instruction | No application fetch |
| B | Version 5, floor 6 | No application fetch |
| B | Version 5, floor 3 | Monitor store, denied read, revocation |

## Installation and confirmation

The `+confirm` run uses the same Ibex, policy core and signed boot path
with separate release and recovery keys. A trusted snapshot flag at
`0x300000fc` selects recovery verification. Install the 64-word candidate
in B while A remains preferred. Read B back into the locked window.
The ROM verifies an independent version-5 recovery image (source 2,
mask 4) and writes its private verdict at `0x40000040`. The
[recovery controller](rot-recovery.md) binds that verdict to the
attempt, source and digest. The ROM then verifies the candidate
(mask 3) and responds at `0x40000000`. Both decisions use Ed25519.

The update test program reports progress and loops. It does not issue
the negative PMP probe used by the trial-only test. The [watchdog](rot-health.md)
waits for a separate, attempt-tagged supervisor check. The test bench
models that decision and verifies that the application marker alone
cannot advance policy. An approved trial proceeds in this order.

1. Pause the simulated host clock at a falling edge. Retain PMP while
   execution permission is withdrawn during publication.
2. Commit version 5 from floor 3 through the protected policy adapter.
   Check the three inactive bank writes and selector update.
3. Require policy confirmation before changing the preferred slot to B.
   Read the selector back, cold reset, and check that both floor 5 and
   preference B return with no stale confirmation or recovery verdict.

All three installation cases passed in simulation. The negative cases
change a recovery instruction or reject the running
trial through the supervisor. Neither case may change the floor or
preferred slot. An inactive slot may contain unconfirmed bytes.

## Cold boot and interrupted publication

The `+restore` simulation begins with a version-3 slot A and installs
version 5 into B. It saves both retained arrays immediately after the
policy selector write, before readback and before the independent slot
selector changes. The test completes publication and boots the updated
device. It then cold boots the saved state to replay the interruption.

The [fallback supervisor](rot-fallback.md) controls source selection
and boot attempts. After a primary rejection it aborts the policy,
image and host clients, reloads the floor, and stages the recovery
bytes from the same protected array used during installation. The ROM
verifies the selected image from scratch. Source 2 uses the recovery
key and mask 4. A and B use release credentials and mask 3. Each
successful boot must execute a user-mode store from its own image.
The test rejects any attempted write to policy or slot storage on restart.

| Retained state | Observed result on Ibex |
| --- | --- |
| Floor 5, B preferred | Signed B executes and writes `0x51` |
| Floor 5, A preferred | Version 3 is rejected, signed recovery executes and writes `0x52` |
| Invalid selector | Signed recovery executes and writes `0x52` |
| Invalid selector and damaged recovery | Recovery verifier rejects the image and the host halts |

The separate [reset sweep](rot-fallback.md#reset-sweep) exercises
every acknowledged write boundary in both directions with modeled
verification. The live Ibex run uses the selected cases above.

## Return to normal boot

The `+repair` test starts with a corrupt selector, version 3 in A, an
empty B and a rollback floor of 5. Ibex executes authenticated recovery
(marker `0x52`). The fixture supplies a health verdict and a privileged
[repair request](rot-repair.md) bound to attempt 2. The controller
isolates the host and clears prior authorization before attempt 3.

The installer preserves A and stages version 5 in B. The verifier checks
the release and recovery images again. After a separate health check,
confirmation must leave the floor at 5 with zero policy writes. The
test requires successful selector readback, cold reset and a fresh
authenticated boot of B (marker `0x51`).

## Firmware storage over SPI

The `+repair-nor` variant connects the [NOR storage top](rot-nor.md)
to the slot port. The [device model](../tb/rot_nor_device.sv) decodes
the serial pins. The fixture uses 64-word slots in separate 4 KiB
sectors, followed by two journal sectors. Policy still uses its own
retained word array.

The initial journal contains generation zero for A and a partially
programmed generation one for B. A is intact but below the floor.
The test requires the old firmware to be rejected before authenticated
recovery runs. Repair must leave A intact, program B, publish generation
one and preserve the floor. Before cold boot the fixture clears the
payloads in the direct word model. The same simulated NOR device retains
both sectors and the journal. Only reads through the serial port can
supply B for fresh verification and execution.

## Combined controller on Ibex

`test-rot-combined-boot` substitutes [quarc_rot_boot](rot-combined.md)
for the discrete policy, slot, staging and SPI modules in the preceding
scenario. The fallback supervisor queues recovery loading until protected
policy has been sensed. The fixture observes the internal logical flash
port to check publication order and advance the external repair monitor.
These hierarchical observations are simulation instrumentation. The
NOR journal performs its own selector checks. No simulated word-array
response feeds its read path.

The test checks that confirmation stays visible while the selector is
written and verified. An earlier wrapper gated confirmation with the
slot sequencer's staging indication, which drops at the start of
publication. The combined controller keeps the confirmed image visible
through readback while its lock and authorization remain valid.

## Signed boot with an OTP floor

`test-rot-otp-boot` connects the combined controller's policy port to
the [floor counter and runtime adapter](policy-counter.md#runtime-macro-adapter).
The [policy fixture](../tb/rot_policy_device.sv) models four OTP slots and
a private SPI F-RAM. Firmware and the preference journal travel over
the separate SPI NOR interface. The old logical arrays only monitor
transactions in this configuration.

The fixture starts Locked with floor 3 in OTP slot zero. It stages B,
authenticates independent recovery and the release on Ibex, observes
the user-mode trial and supplies the supervisor's approval. Programming
slot one requires an authorized commit and three completed inactive-bank
writes. The test checks the durable version-5 OTP entry and NOR journal
after publication. It then resets the clients between independent
retained-state examples and checks the executing image's marker.

| Retained state | Observed result on Ibex |
|---|---|
| B published, floor 5 | B executes and writes `0x51` |
| B staged, floor 3, A preferred | A executes and writes `0x50` |
| Floor 5, B journal erased or partially programmed | Reject A, authenticate recovery and write `0x52` |
| Factory F-RAM replayed while OTP retains floor 5 | Halt without firmware execution or a storage write |

The full simulation passed. To reproduce only the stale-media case with
a preloaded OTP record, run
`make -j1 test-rot-otp-boot ROT_BOOT_ARGS="+restore +replay-only"`.
The bench records the storage and boot faults before the supervisor
holds the clients in reset. An active policy error permits chip select
to terminate an in-flight NOR read early. All write lengths and ordinary
read lengths remain checked.

These are reconstructed device states. No runtime operation clears an
OTP entry. The separate `make test-policy-otp` test resets the managed
controller on each modeled edge of floor publication. Neither test
models analog programming margins or measures physical power loss.

## Limits

The monitor store demonstrates execution only. The test supplies trusted
metadata, expected digests, roles, lifecycle record, an immutable recovery
array and retained word models. Physical power loss and
a real platform health assessment remain open. The simulated host pause
is a fixture convention. The direct CSR taps, fault injection and monitor
are simulation instrumentation. A product must provide a trusted protection
signal, gate the immutable handoff code separately from verifier data
access, and qualify trap handling, register clearing, master identity,
timeouts, recovery and durable updates.
