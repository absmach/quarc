# Quarc RoT integration contract

**Interface draft 0.1.0, 25 December 2026.** The proposed tag
`rot-v0.1.0` has yet to be issued. Pin the full reviewed commit and
record it with the integration evidence. After stabilization incompatible
changes require a new module major version.

The embedded profile authorizes execution and controls lifecycle and
rollback policy. It operates independently of any CPU, transport, firmware
format or signature algorithm. The [family strategy](ip-family.md) and
[technical decisions](ip-decisions.md) describe the other profiles.

## Delivery boundary

See the [design record](rot-design-record.md) for alternatives, access rules
and the recovery obligations at each publication step.

Quarc supplies the policy RTL, timing contract, fixtures and component
proofs. The optional [ROM example](rot-rom.md) demonstrates one trusted
verifier using synthetic inputs. An integrator can supply its own hardware
or immutable firmware verifier through the same private signals.

The optional [anchor reader](rot-anchors.md) checks two protected signer
identities and retirement bits for the verdict and recovery decisions.
Separate private controllers handle [factory provisioning](rot-provision.md)
and [signer retirement](rot-retire.md). The optional [shared storage
controller](rot-storage.md) arbitrates all three clients.

The optional [policy NVM adapter](policy-nvm.md) converts the two-bank
interface into a private 32-bit word port with durable readback.
The [factory initializer](policy-nvm.md#factory-initialization) prepares blank
media. The [managed profile](rot-managed.md) combines both clients with
the policy core and controls ownership of the protected word port.
The [recovery module](rot-recovery.md) binds an independent
verifier result to the update attempt.
The optional [image window](rot-image.md) locks a bounded stream of
firmware words before verification and gates reads with RoT permissions.
The optional [A/B controller](rot-slots.md) loads that window and updates
the protected slot preference after trusted confirmation.
The integrator owns the loader, release format, key provisioning, protected
memory backend, isolation, source selection, retry policy and deadlines.
Keep these in the consuming repository. Before enabling production boot,
test all sources against the same policy, check every bus master, inject
resets during publication and qualify storage durability and freshness.

## Dependency audit

Compile [the four-file list](../rtl/rot/quarc_rot_v1.f) from the Quarc root.
[The fixture](../tb/tb_quarc_rot.sv) contains a complete named-port instance.
The policy fixture models storage contents and verifier responses.

| Source | Reuse and limits |
| --- | --- |
| [quarc_rot_v1.sv](../rtl/rot/quarc_rot_v1.sv) | New execution gate, attempt binding, health and release sequencing. No host register interface. |
| [policy_store.sv](../rtl/policy_store.sv) | Reuses the [two-bank record](policy-store.md) with delayed programming acknowledgement. External protected storage must provide atomic selection. No key hashes or revocation bits in this record. |
| [lifecycle.sv](../rtl/lifecycle.sv) | Managed mode restores state. All transition and bus inputs tied inactive. Locked alone is eligible. RMA requests a wipe. Synchronous cold reset initializes the shadow before protected restore. |
| [rollback.sv](../rtl/rollback.sv) | One verdict per attempt and a retained local floor. Wrapper also checks the selected record and delays confirmation until publication. Cold reset restores the configured minimum. Protected storage supplies the durable floor. |
| [boot_guard.sv](../rtl/boot_guard.sv), excluded | Quarc-specific 32 KiB ROM, SHA3-256 MMIO and fixed version pin. |
| [pmp.h](../fw/pmp.h), excluded | Quarc's memory map, lock checks and confirmation doorbell belong to the standalone ROM. The platform must supply its own memory permissions and independently enforce non-CPU access restrictions. |

No Ibex, SHA engine, KEM, NTT, key slots, entropy source, SPI, board
top or firmware enters the file list. Preserve [CERN-OHL-P-2.0](../LICENSE-HARDWARE)
for RTL and [Apache-2.0](../LICENSE) for documentation, tooling and testbenches.
Retain existing notices in each checkout.

## Integration contract

All signals are synchronous to `clk_i`. Inputs are active high except the
two active-low resets. Sample on rising edges. The platform synchronizes reset release
and transfers multibit transactions coherently. Hold reset for at least one
edge with the clock running. Block fetch and writes at the system boundary
through reset, clock loss and power sequencing. Authorization is a level,
never a permanent latch in the adapter.

| Boundary | Contract |
| --- | --- |
| Reset | Assert `cold_ni` low on power-up and flush all outstanding replies. It clears the attempt counter. Pulse `rst_ni` low for warm reset or `abort_i` high for a failed attempt, watchdog, lost isolation or unsafe suspend. Both clear execution approvals and preserve the last accepted ID. Retained mutable code must be verified again. |
| Recovery | Hold `storage_valid_i` low until both banks and selector are freshly sensed and old operations settled. `storage_error_i` causes a halt. Assert `trust_valid_i` only with usable protected anchors and current revocation policy. Never derive it from a host status bit. Missing inputs withhold release. |
| ROM | `rom_enable_o` permits immutable code only. The platform keeps candidate RAM non-executable. Assert `pmp_locked_i` and `ram_locked_i` after locking CPU permissions and preventing changes to the candidate bytes, executable bounds and mapping through CPU, DMA, loader, debug and every other master. Maintain both through execution. |
| Start | Pulse `start_i` with `start_ready_o`. Supply a strictly increasing nonzero 32-bit `attempt_i`, a two-bit `source_i` (0–2 platform-defined, 3 reserved) and nonzero 256-bit `image_i` identifying the locked image. No wrap. The trusted sequencer owns IDs and retry order. |
| Verification | Pulse `verdict_valid_i` only with `verify_ready_o`. Echo attempt, source and digest on `verdict_attempt_i`, `verdict_source_i` and `verdict_image_i`. The trusted verifier supplies `version_i` from the authenticated manifest, `signature_ok_i` for the target, extent and actual bytes, and `key_allowed_i` after revocation checks. Agree on one digest encoding across both producers. The wrapper compares all 256 bits. |
| Execution | `app_enable_o` is the only mutable fetch authorization. `trial_o` indicates an approved trial. The platform must switch PC and flush stale fetches at the ROM handoff. Stall execution whenever both enables are low, including during publication. Neither ordinary MMIO nor application-controlled signals may supply trusted inputs. |
| Health | Pulse `health_valid_i` in trial with matching `health_attempt_i` and a trusted `health_ok_i`. `healthy_o` indicates acceptance. Define independent health evidence for the platform. |
| Commit | After health acceptance, pulse `commit_i` with matching `commit_attempt_i`. Require independent `recovery_ok_i` and `recovery_version_i` at least as high as the candidate. The platform must preserve an authenticated, bootable recovery image under the new key and version policy. `confirmed_o` resumes execution after storage readback. Equal versions avoid writes. |
| Service | Debug stays disabled. Manufacturing, Provisioned and RMA cannot execute in this profile. No lifecycle programming endpoint exists. Route `wipe_req_o` to an isolated wipe controller. `wipe_done_i` must go low then high after erasure. No return to application execution from RMA. |
| Status | Expose only read-only diagnostics. `lifecycle_o` uses 0 Manufacturing, 1 Provisioned, 2 Locked, 3 RMA. `floor_o` reports the selected minimum when ready and all ones otherwise. These values alone never grant permission. |

Set independent inactivity and total deadlines for the verifier, storage
and trial. Bound retries and authenticate recovery under the same policy.
Flush old messages on abort and cold reset. All valid and command pulses
last one cycle except the held storage requests described below.

### Storage and failure handling

Keep both 68-bit bank inputs and the two-bit selector stable through each
programming acknowledgement. `bank_we_o` selects the inactive bank and
`selector_we_o` publishes it. Treat each held request as one operation.
Accept the corresponding data once and pulse `program_ack_i` only on durable
completion. An acknowledgement outside an active request halts the wrapper
with code 1. Provide fresh readback by the next edge. Signal errors explicitly.
After interruption, quiesce the adapter and re-sense before release. The
atomic selector determines the surviving record, including a switch that
completed before an acknowledgement was observed. Never fall back to a
stale bank. Rewritable banks require a different adapter for one-time fuses.

`failure_o` is sticky until reset or abort. Codes are 0 clear, 1 storage,
2 lifecycle, 3 trust loss, 4 lock loss, 5 start, 6 verification or rollback,
7 health, 8 recovery or commit and 9 inconsistent completion. Sample before
abort. A trusted controller must contain outstanding accesses on any failure.

## Focused evidence

The [annotated example](rot-handoff.md) follows the 25-cycle trace
checked by `make test-rot` and lists the adapter's obligations.

CI runs the policy simulation, trace comparison and lint in a temporary
directory containing only the Makefile, RTL list, four RTL files, testbench
and expected CSV. This check needs Make, Icarus and Verilator. Run from
Quarc on one available Linux core, substituting its ID if needed.

```sh
taskset -c 0 make -j1 test-rot-isolated
taskset -c 0 make -j1 test-policy-store test-rollback test-lifecycle SIM=icarus
taskset -c 0 make -j1 formal-rot formal-policy_store formal-boot_policy formal-lifecycle_fsm formal-rollback formal-bus_decoder
```

| Scenario | Evidence for this draft |
| --- | --- |
| Trial, health, eligible recovery, equal-version confirmation and upgrade | Simulated with mock inputs. A separate [Ibex ROM fixture](rot-rom.md) checks signatures through trial. Product integration remains open. |
| Blank, corrupt, unavailable or non-Locked policy, absent anchors and PMP | Simulated denial. Physical provisioning and debug wiring external. |
| Abort, stale ID, wrong image or source, revoked key, old version, failed alternate-source verdict | Simulated. Sequencer deadlines, slot order and signature authenticity external. |
| Delayed writes, errors, dropped writes, resets before and after selection | Simulated. Physical persistence and atomicity assumed. |
| Unauthorized writes, transitions and early debug | No host port, lifecycle programming tied off, debug tied low. Existing decoder isolation proof applies to Quarc SE. Platform wiring requires separate review. |
| Standalone compatibility | Quarc simulation top elaborated with Icarus. Three existing unit tests and five focused proof targets passed. The SE top uses single-cycle storage. The standalone store proof allows arbitrary acknowledgement delays. |
| RoT boundary | Icarus simulation with assertions and Verilator lint passed. Wrapper safety properties proved by induction. [Out-of-context ECP5 routing](rot-ecp5.md) met 25 MHz for both profiles. Board regression and product integration remain open. |

### Wrapper proof scope

Run `make formal-rot` with SymbiYosys and Yices. The [proof target](../formal/rot.sby)
elaborates the [wrapper](../rtl/rot/quarc_rot_v1.sv) with the actual policy
store, lifecycle and rollback controllers. The only environmental assumption
is a cold reset on the first sampled edge. Later resets, attempts, storage
responses and verdict signals are unconstrained.

The assertions check the following properties by induction.

- ROM and application permissions exclude each other. Debug stays disabled.
  Application permission and storage writes require both memory locks,
  live trust inputs and Locked lifecycle.
- Attempt IDs increase between cold resets. The wrapper preserves the
  accepted identity and checks the echoed attempt, source, digest, signing
  decision, key permission and version before entering trial.
- Health and commit must identify the same attempt. Recovery must meet the
  candidate version. Writes occur only during publication with execution
  withheld. Confirmation requires completed readback at the accepted floor.
- An unexpected programming acknowledgement halts the live wrapper. The
  failure code persists until abort or reset.

Separate covers reach trial, confirmation with a delayed write, confirmation
without programming, stale verdict denial, unexpected acknowledgement in
Run and lock withdrawal after execution. These traces demonstrate reachability.
The proof cannot establish the truth of external claims, guarantee progress,
or establish persistence across a physical power cycle. See the separate
[storage proof](policy-store.md) for its memory model.
