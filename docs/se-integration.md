# Quarc SE integration specification

**Decision, 30 December 2026.** Integrate the standalone secure element
on FPGA at 25 MHz. Reuse the [RoT policy contracts](rot-package.md)
and [Crypto evaluation baseline](crypto-baseline.md). The first SE
configuration builds on the existing `quarc_top` boot path. Keep the
dedicated processor, locked memory protection and private RAM in SE.
Keep product transport, manufacturing and identity decisions here.

## Trust boundaries

| Boundary | Authority and data |
| --- | --- |
| Startup | A trusted configuration supplies the ROM measurement and version. Recover the selected policy record and check the rollback floor before releasing Ibex. |
| Private compute | Ibex with 16 PMP regions boots the 32 KiB ROM. Preserve the 32 KiB data RAM at 0x00014000–0x0001BFFF for the default build. Keep the smaller fit experiment optional. |
| Lifecycle | The live controller and recovered policy must agree on Locked before field negotiation. Provisioning needs a separate trusted interface. Pending transitions, RMA and wipe close field admission. |
| Identity | A future supervisor authenticates enrollment, binds the device credential and peer pin to the owner, and supplies explicit use grants. SPI and ordinary CPU writes cannot establish this authority. |
| Crypto | Use the channel's private KEM, signing, key derivation and record interfaces. Keep scalars, shares, traffic keys and transient plaintext out of public buffers and CPU-readable diagnostics. |
| External host | Untrusted SPI carries public negotiation fields and encrypted records. Only complete authenticated commands may reach the dispatcher. Check the live session, caller, lifecycle and operation permission again before committing any side effect. |

An external SPI master has no APB bridge into the private SoC. The
[embedded Crypto service](crypto-core.md) contains no CPU. The historical
Ibex mailbox profile remains a separate regression reference.
The existing ML-KEM block and the channel's private engine need an explicit
ownership and arbitration decision before the combined build. Measure
memory ports, area, cleanup latency and timing before choosing sharing.
The channel alone used 63,007 of 83,640 ECP5 logic cells. Fit of the
complete product remains open.

## First implementation · platform eligibility

`QUARC_SE_ADMISSION` exposes two internal supervisor signals on
[quarc_top](../rtl/top.sv). Do not assign them to board pins.
The [gate](../rtl/se/quarc_se_admission.sv) requires the boot guard's
run signal, committed boot confirmation, recovered policy ready, both
state values equal to Locked, and no transition, wipe or fault. It
requires qualification on the preceding edge and current inputs.
A disqualifying input closes eligibility combinationally. Resumption
requires a new qualified edge.

The measured [startup macro](../fw/pmp.h) locks PMP, reads back the
configuration and acknowledges startup. Confirmation depends on this
trusted firmware sequence. The gate has no independent hardware PMP
readback. A different ROM needs equivalent validation. Policy storage
is modeled in the default simulation.

`se_fault_o` combines boot failure, policy error, lifecycle fault and
all three exported Ibex alerts. A fault sampled on a rising edge remains
latched until the SoC power-on reset. Reset holds eligibility low. This
conservative first profile treats minor alerts as fatal for host access.
The active Ibex configuration determines which alert sources can fire.
An injected alert checks wiring and response only.

`se_eligible_o` is a prerequisite for negotiation. It confers no command
permission. There is no host consumer yet. SPI output remains tied low.
This stage does not reset Ibex on an alert or acknowledge global erasure.

## Hardware command dispatch

Build `quarc_top` with `QUARC_SE_ADMISSION` and `QUARC_SE_CRYPTO`.
This optional configuration uses the normal measured SE boot ROM, one Ibex
and one private ML-KEM engine. The [bus](../rtl/bus.sv) instantiates the
[hardware sequencer](../rtl/crypto/quarc_crypto.sv) in place of its direct
CPU-controlled engine. Both the old key command page at `0x10000400` and
the reference firmware mailbox at `0x10000900` are unmapped. The
`QUARC_CRYPTO` firmware profile is mutually exclusive.

The synchronous APB port and its dedicated grant, abort and slot-mask
inputs belong inside the SE trust boundary. Keep them off package pins.
A future authenticated dispatcher must provide exclusive ownership and
drop the grant between clients. Boot eligibility alone cannot issue a
command. The supervisor must handle timeout and entropy failures. Private
session shares terminate inside the bus until a trusted consumer is bound.

This build starts from a modeled Locked record with empty volatile slots.
It supports public-key encapsulation under a trusted grant for slot 0.
Locked policy denies generation. Decapsulation requires a provisioned key
and remains unavailable on this cold-start path. External SPI, persistent
key restoration and the authenticated channel are separate work.

The [simulation](../tb/tb_se_crypto.sv) checks the real Ibex PMP registers,
denial before boot and without a grant, a complete ML-KEM ciphertext and
the private session against known answers. It substitutes deterministic
entropy words while retaining the source handshake. Bus requests injected
after PMP verify that both legacy CPU pages return an error and zero data.
The simulation also checks
immediate revocation on a transition and a CPU alert during execution,
followed by engine cleanup with the fault latched. This is a focused
engine check, not whole-chip erasure evidence.

## Public SPI transport

The [SPI v1 prototype](se-spi.md) buffers one complete public exchange.
Its Python host and RTL pass simulation with synthetic responses. The
[authenticated status endpoint](se-spi.md#authenticated-status) connects
this interface to the Crypto channel after confirmation in a separate
bench. The SoC pins remain disconnected pending trusted grants and
negotiation over SPI.

## Implementation and acceptance order

1. **Boot and admission.** Verify real ROM execution, confirmation,
   manufacturing denial, bad measurement, transition withdrawal and
   latched fault. Prove the gate for arbitrary synchronous inputs.
2. **Transport.** Specify the versioned public transaction format, byte
   order, lengths, error encoding, chip-select cancellation and clock
   constraints. Test the SystemVerilog SPI front end with asynchronous
   clock phases, truncation, stalls and reset before connecting commands.
3. **Dispatch and isolation.** Start with an authenticated status exchange.
   Verify the Python host through the transport model. Compare accepted
   and denied commands in all lifecycle states. Assert no observable
   private data or partial command effects on invalid frames.
4. **Alert and cleanup.** Aggregate alerts, revoke grants immediately,
   maintain clocks for all scrubbers and collect per-client completion.
   Check stuck acknowledgements, escalation and restart. Signer wipe
   alone cannot acknowledge whole-chip erasure.
5. **Device services.** Bind durable credentials, provisioning, rotation,
   retirement, signed updates, rollback recovery and fresh attestation.
   Exercise power interruption on modeled storage before board tests.
6. **Product evidence.** Complete the host SDK and integrated FPGA route,
   validate physical I/O, entropy and storage, then use the
   [silicon plan](se-silicon.md) for macro binding and OpenROAD work.

## Reproduction

```sh
make -j1 test-se-spi
make -j1 formal-se_admission
make -j1 test-se-admission test-se-crypto SIM=verilator
```

The [integration bench](../tb/tb_se_admission.sv) initializes a test
policy record and injects faults in simulation. The proof covers the
gate in isolation. Keep processor-level assurance, independent review
and physical validation separate.
