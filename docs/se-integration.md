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
The host and APB evaluation builds each instantiate one private ML-KEM
engine. The channel owns it in the host build. Simultaneous APB and
channel requests would require arbitration and a cleanup protocol.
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
permission. The base SoC ties SPI low. The host profile supplies its own endpoint.
The admission gate reports faults to the host controller, which coordinates processor reset and cleanup.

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
The [endpoint](se-spi.md#negotiation-over-spi) connects the Python host
to the Crypto channel for negotiation, mutual confirmation and encrypted
status. The base build keeps its SPI pins inactive.

## SE host profile

Build [quarc_se_host](../rtl/se/quarc_se_host.sv) with
`QUARC_SE_HOST` and `QUARC_SE_ADMISSION`. This optional top connects
the measured boot SoC, [volatile enrollment](../rtl/se/quarc_se_enrollment.sv),
the Crypto channel and the SPI endpoint. The CPU has no channel MMIO.
The host profile removes the direct CPU KEM and excludes both
`QUARC_SE_CRYPTO` and `QUARC_CRYPTO`. The external board wrapper must
use `miso_oe` for pad control. Keep supervisor, enrollment, entropy and
diagnostic signals internal and synchronous to the exported clock.

1. Supply three independent entropy streams and a nonzero owner. Wait for
   measured boot and Locked eligibility. Assert `authorized`, hold
   `generate_grant_i` through generation and pulse `generate_i` when
   `generate_ready` is high. This creates a volatile signing identity.
2. After `key_valid`, read the 1,952 public bytes via the synchronous
   address port. The trusted provisioner authenticates the key and
   supplies the [device and peer identifiers](channel.md#provisioning-and-ownership).
   Hardware compares `device_i` with the first 32 bytes of the SHAKE256
   public key digest captured inside the ML-DSA key generator.
3. For storage-enabled builds, supply the protected record described
   below. Keep `enroll_i` low until `enroll_ready`. Pulse it for one cycle
   with nonzero `device_i` and `signer_i`. A mismatch consumes the request.
   A held request cannot cross boot, generation or revocation.
4. After enrollment assert `negotiation_i` for the whole exchange and
   supply `status_grant` for this peer by confirmation. Status withdrawal
   drops the pending response. Negotiation withdrawal closes the channel.
   Loss of eligibility or authorization also revokes the signing identity.
   Owner changes invalidate enrollment. Clock all scrubbers through cleanup.

## Enrollment record

Both profiles require a live signing key and a matching device identifier.
The default volatile profile trusts the provisioner to select the peer.
With `HasStorage=1`, a separate internal record port constrains that choice.

| Input | Meaning |
|---|---|
| `record_valid_i` | Backend has authenticated the complete current record and checked its epoch and retirement status. |
| `record_owner_i` | Nonzero 32-bit owner matching the current grant. |
| `record_device_i` | 256-bit device identifier matching the live public key digest. |
| `record_signer_i` | Nonzero 256-bit peer identifier matching the enrollment request. |

Keep the record stable and valid throughout use. Withdrawal or a change
to the owner, live key digest or peer immediately masks the binding and
closes SPI access. A sampled mismatch clears enrollment. The record
port belongs to the protected backend. Never drive it from SPI, CPU
writes or raw external memory. Tie it low in the volatile profile.

The [enrollment proof](../formal/se_enrollment.sv) checks both profiles
with arbitrary requests and record values. The host bench models record
recovery and checks the public key digest against the Python host.
The backend still has to authenticate its stored bytes. Reusing an
identity across cold boots also requires protected recovery of the
signing key. A newly generated key cannot use the old device record.

## Host alerts and cleanup

The [alert controller](../rtl/se/quarc_se_alert.sv) owns the channel
grant. It waits for cleanup at cold start and after loss of eligibility,
authorization or a nonzero owner. Keep clocks running throughout cleanup.
A platform or entropy fault closes the grant immediately. A signer fault
blocks its own outputs immediately and the controller samples it while
granted. These faults latch `fatal` until cold reset. Rejected peer
messages follow the channel protocol and do not by themselves trigger
a device-wide fault.

| Completion input | Condition during isolation |
| --- | --- |
| `wiped` | Managed signer reports an empty slot and idle verifier |
| `kem_clean` | Private KEM reset boundary passed, engine idle, slots and session invalid |
| `exchange_clean` | Handshake and X25519 state machines idle |
| `slot_clean` | Session derivation and traffic key slot idle |
| `gcm_clean` | AES-GCM quarantine sweep finished |
| `ram_clean` | Processor RAM, both CPU SHA-3 shares and both CPU NTT banks overwritten and verified zero |

The controller requires all six inputs together on two consecutive
clock edges while isolated. A client that withdraws completion prevents
release. The default deadline is 1,048,576 clocks per cleanup attempt,
about 41.94 ms at 25 MHz. This is a prototype watchdog setting. A timeout
asserts `escalated` and `fatal` and blocks restart and `cleanup_done`
until cold reset, even if a late completion arrives.

## Storage cleanup interface

The default `quarc_se_host` has volatile credentials and `HasStorage=0`.
Tie both storage inputs low in that configuration. For any retained
backend set `HasStorage=1` and connect these internal synchronous signals.
Keep the backend running on the exported clock while Ibex is reset.

| Signal | Direction at host | Contract |
|---|---|---|
| `storage_req` | Output | Isolate storage clients, drain accepted work and clear volatile working keys. |
| `storage_retire` | Output | While requested, additionally retire the durable binding and verify retirement. |
| `storage_ack` | Input | Assert only after the requested work completes. Hold high until request drops, then return low. |
| `storage_fault` | Input | Report an unverified result or storage failure. This blocks grant and completion until cold reset. |

The host waits for a low acknowledgement before raising the request.
It samples acknowledgement high twice, drops the request and waits
for acknowledgement to return low. Only then can the six other inputs
qualify cleanup. The same deadline covers the entire exchange. Keep
the backend isolated until a new grant. A falling request alone gives
no permission to use a key.

Ordinary reset, grant loss and alerts preserve the durable binding.
Retirement requires recovered RMA policy and matching, fault-free
lifecycle state outside a transition. A scope change cancels the
outstanding handshake. The backend must drain any accepted work and
support idempotent retirement after interruption. A stale or stuck
acknowledgement cannot complete the new request.

The host bench uses a delayed storage model. It retains a binding
through a restart, retires it during RMA and tests a storage fault
during boot. The model checks control sequencing only. It supplies
neither authenticated enrollment nor persistent key storage.

## Processor reset and verified RAM cleanup

The host profile holds Ibex and the boot guard in reset at cold start
and on the clock edge that accepts a revocation. The
[RAM controller](../rtl/se/quarc_se_ram.sv) takes exclusive control of
the existing data port. It writes zero with all byte lanes enabled,
then reads every word back, including the final synchronous response.
During this interval it suppresses CPU responses. Missing read validity
or nonzero data latches a fault and prevents completion until cold reset.
An interrupted sweep restarts at word zero. At 25 MHz the 32 KiB pass
takes 16,385 clocks (about 655 µs), excluding other clients and release
qualification. The compact RAM test covers 16 KiB separately.

The [peripheral controller](../rtl/se/quarc_se_peripheral_scrub.sv)
runs in parallel with processor RAM cleanup. It overwrites all 64
half-lanes in each CPU SHA-3 share, including unused addresses. It
checks both shares independently so equal nonzero values cannot cancel.
It also starts the CPU NTT's existing wipe operation, waits for completion
and reads all 512 coefficients through the client port. Each response
gets its own cycle because the read pointer advances on that edge.
The controller suppresses the wipe interrupt to Ibex and returns the
NTT to reset. A missing request acknowledgement or failed readback
latches a fault. A stalled wipe trips the aggregate deadline.

`cleanup_done` is sampled while the processor is held. It can coexist
with a latched fatal alert and never grants access. For a nonfatal
revocation, keep `authorized` low through a rising edge with
`cleanup_done` high. The boot guard then measures ROM again. Eligibility
requires new firmware confirmation and PMP setup before a fresh grant.
Regenerate and enroll the signing identity. Ordinary session close
preserves the scalar generator stream. A full host wipe resets the
generator and requires fresh entropy.

The lifecycle controller remains on power-on reset so it can observe
the wipe request and a fresh completion while the CPU is held. A
recovered RMA record keeps Ibex and SPI disabled even after acknowledgement.
Field lifecycle transitions stay disabled. The host profile retains
the lifecycle banks, selector and rollback floor through cleanup.
Erasing them would lose the security policy. The channel has no retained
key backend in this build. The separate [retained RAM](key-slots.md)
prototype verifies both copies and reports a sticky storage fault.
The [F-RAM lab profile](guides/ulx3s-crypto.md#encrypted-spi-f-ram-board-profile)
also verifies its two record banks. Its volatile root requires clearing
both banks at cold startup. Durable enrollment must survive ordinary
reboots and distinguish session cleanup from permanent retirement.
The lab profile cannot serve as a durable identity store. A backend
adapter must implement the [storage handshake](#storage-cleanup-interface).

The SE host build uses the unmodified Ibex release with its official
`SecureIbex` parameter. Reset clears the register file and the fetch, FIFO
and writeback registers. A second core runs in lockstep and the register
file carries ECC. Each read response has an integrity code. The codes are
made at the processor port from returned data, so they cover the core's own
inputs, not errors in the memories or the bus. A mismatch raises the major
alert, which closes the SE until a cold reset.

`test-se-host` checks the cleared registers and flips one bit in an
instruction code, a data code and the program counter. The processor alone
grows from 19,166 to 37,831 LUT4 and from 2,671 to 7,318 flip-flops in ECP5
synthesis. The other builds keep the smaller configuration, and the
[published layout results](crypto-layout.md) predate this change.

Simulation checks the flip-flop register file during reset and the PMP
policy after boot. These checks cover selected registers
and the listed memories. Public SPI buffers are invalidated logically.
Whole-chip physical erasure and external NVM remain unverified.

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
make -j1 test-se-spi test-se-alert test-se-ram test-se-peripheral-scrub
make -j1 formal-se_admission formal-se_enrollment formal-se_alert
make -j1 test-se-host
make -j1 test-se-admission test-se-crypto SIM=verilator
```

The [admission bench](../tb/tb_se_admission.sv) initializes a test
policy record and injects faults in simulation. The [host bench](../tb/tb_se_host.sv)
uses deterministic entropy, a test owner and simulated out-of-band
enrollment. It runs the [Python exchange](../tb/test_se_status.py) over SPI
and injects an Ibex alert with an encrypted response pending. It checks
aggregate completion and directly inspects the session key registers
and pin outputs. It seeds the CPU memories before startup and restart,
then injects SHA-3 and NTT readback errors in separate runs. The
[peripheral test](../tb/tb_se_peripheral_scrub.sv) checks interrupted
cleanup, missing acknowledgement, delayed completion and a nonzero
final coefficient. The [controller test](../tb/tb_se_alert.sv) stalls each
client individually. The [alert proof](../formal/se_alert.sv) uses a
three-bit deadline and arbitrary completion inputs. ABC PDR checks
that completion requires two acknowledged request cycles during
the current hold with the same retirement scope. Admission and
enrollment have separate proofs. Keep processor-level assurance, independent review
and physical validation separate.
