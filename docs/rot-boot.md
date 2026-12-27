# Signed trial boot on Ibex

The [simulation](../tb/tb_rot_boot.sv) connects [managed policy](rot-managed.md),
[A/B staging](rot-slots.md), the [locked window](rot-image.md) and the
[RV32IMC verifier](rot-rom.md) on one Ibex. It tests the first execution
handoff in [RoT v0.2](release-plan.md). The fixture stays outside the
processor-independent RTL package and the standalone board image.

## Reproduce

Install the [live ROM prerequisites](rot-rom.md#run-the-example) and run
`make -j1 test-rot-boot` from the repository root. The test builds the
Rust verifier, generates the signed test inputs, and compiles the Ibex
simulation with Verilator. It needs no signing secrets. The public key
and signature in the [vector generator](../tb/test_rot_rom.py) are for
this 256-byte test application only.

## Handoff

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
| `0x50000000` | 8 B | Denied | RW | Test monitor |

PMP defines upper bounds. The bus accepts only defined transactions.
With `mseccfg.MML` set, the five machine entries have the lock bit set
and the two user entries have it clear. User code cannot change PMP
CSRs. The monitor continues checking both user entries because privileged
code could change them. The other nine entries are locked off.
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

## Limits

The monitor store demonstrates execution only. Health, recovery and
commit inputs stay inactive. The test supplies trusted metadata, expected
digest, roles, lifecycle record and read-only media. The direct CSR taps,
fault injection and monitor are simulation instrumentation. A product
must provide a trusted protection signal, gate the immutable handoff code
separately from verifier data access, and qualify trap handling, register
clearing, master identity, timeouts, recovery and durable updates.
The test timeout only guards the simulation.
