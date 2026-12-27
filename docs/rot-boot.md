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
2. Run the verifier at `0x10000080`. It reads the actual source, length
   and floor, hashes the locked bytes, checks the Ed25519 signature
   and writes the private response. The policy core checks the response
   against the active attempt, source, digest and floor.
3. Reset Ibex across the change of instruction source. During authorized
   trial execution, serve its instruction bus from the same locked window.
   The first fetch must reach word 32 at `0x30010080`. A four-instruction
   program writes `0x51` to the simulation monitor at `0x50000000` and
   loops. Any other application data access fails the simulation.
4. Withdraw the modeled memory protection grant after the store. Check
   that instruction requests and responses stop immediately and restoring
   the grant alone cannot resume execution.

| Preferred slot | Case | Expected observation |
| --- | --- | --- |
| A | Version 5, floor 3 | Monitor store, then revocation |
| B | Corrupt signature | No application fetch |
| A | One changed bit in the second instruction | No application fetch |
| B | Version 5, floor 6 | No application fetch |
| B | Version 5, floor 3 | Monitor store, then revocation |

## Limits

The monitor store demonstrates execution only. Health, recovery and
commit inputs stay inactive. The test supplies trusted metadata, expected
digest, roles, lifecycle record, read-only media and an external protection
grant. It does not configure Ibex PMP. A reset handoff resets PMP state,
so the next integration must establish memory restrictions before releasing
the first application instruction. Also qualify register and scratch
clearing, master identity, timeouts, recovery selection, durable updates
and independent health confirmation. The test timeout only guards the simulation.
