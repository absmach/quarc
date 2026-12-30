# Quarc security IP family

**Strategy adopted 25 December 2026.** Abstract Machines will maintain one
family of reusable SystemVerilog security IP in Quarc. The embedded
profiles and the standalone secure element share policy primitives. Each
profile has its own source manifest, release process and evidence requirements.
See the [technical decisions](ip-decisions.md) and [draft RoT contract](rot.md).

## Portfolio and ownership

Quarc publishes reusable IP and maintains the standalone Quarc SE product.
An integrator selects a profile, pins a reviewed revision and owns the
binding to its platform. Internal and external consumers use the same
interface. Customer repositories, product formats, private specifications,
test captures and derived build artifacts stay outside Quarc. Reproduce
upstream issues with synthetic inputs and public interfaces.

```text
Abstract Machines
└── Quarc security IP
    ├── RoT     → embedded boot and policy
    ├── Crypto  → embedded policy and private key services
    └── SE      → standalone secure element product
```

### Commercial opportunity

The first asset to demonstrate is a portable authorization boundary. A team
integrating RoT should be able to evaluate it without adopting the Quarc
processor, key engines or external protocol. A team adding private key
operations should retain the same release, lifecycle and storage model.
A customer needing a separate device should be able to buy or evaluate the
standalone product without integrating security RTL into its application CPU.

| Path | Deliverable a customer can evaluate | Evidence needed before offering it |
| --- | --- | --- |
| Embedded IP | Versioned synthesizable sources, integration guide, reference adapter, regression suite and known constraints | Clean independent build, two integration contexts, scoped verification evidence and measured implementation costs |
| Integration and support | Port to a selected bus, storage macro, process and tool flow, plus maintained releases and errata | Reproducible port, support boundaries, ownership of fixes and a documented update procedure |
| Standalone silicon | Device, development board, provisioning workflow, drivers and lifecycle support | Qualified production flow, working host interoperability, recovery drills and physical validation |

These are proposed delivery models. Pricing, support commitments, service
agreements, certification targets and any alternative licensing remain open.
The present open-source grants stay in force. Commercial readiness requires
evidence of maintainability, integration cost and support in addition to
working RTL. External portability and market demand still need independent validation.

## What we are building

A chip team should be able to answer three questions before choosing a profile.

1. Who decides whether this processor may execute these exact bytes?
2. Which keys and operations require a private hardware path?
3. Does the product require an independent processor, memory and external trust boundary?

| Profile | Primary consumer | Included responsibility | Integration dependency | Current evidence |
| --- | --- | --- | --- | --- |
| **Quarc RoT** | SoCs with an existing CPU | Boot authorization, lifecycle eligibility, rollback, protected storage protocol, debug denial, trial and commit | Immutable entry, verifier, trusted storage, access controls and reset supervisor | Four-file draft, isolated simulation, lint and [wrapper safety proof](rot.md#wrapper-proof-scope) |
| **Quarc Crypto** | SoCs needing private key operations | Key usage enforcement, slots, ML-KEM-768, accelerator datapaths, entropy interface and zeroization | Trusted commands, suitable entropy, private session consumer and platform isolation | [APB4 mailbox](crypto-mailbox.md) connected through private Ibex to the slot enforcer and engine in the reference SoC |
| **Quarc SE** | Products needing an independent security processor or companion chip | Dedicated Ibex, PMP, private memories, boot policy, key services and ultimately device identity, provisioning and host channel | Board or silicon platform, secure manufacturing, protected storage, physical validation and host integration | FPGA SoC, fixed ROM measurement, retained policy, simulated private operations and routed builds |

## Three cumulative product configurations

```text
Quarc RoT     = boot, lifecycle, policy storage and execution controls
Quarc Crypto  = Quarc RoT + private key and cryptographic services
Quarc SE      = Quarc Crypto + isolated compute, memory and device services
```

Each level inherits the obligations of the preceding level. Instantiate a
shared authority once per protection domain. A verified platform service
can satisfy a requirement through a documented adapter. Record that binding
in the configuration manifest and test the full path. The current RTL and
plans provide parts of these configurations. The table below describes the
target architecture.

### Quarc RoT — embedded root of trust

**Consumer.** An SoC that already has a processor and needs a
hardware decision before mutable code may execute. The minimum integration
keeps its existing CPU. Separate immutable ROM entry from candidate execution.
Keep private service keys, host transport and an extra processor out of the
minimal dependency list.

| Capability | Required behavior | Draft implementation and remaining work |
| --- | --- | --- |
| Boot verification | Measure the exact protected execution region and bind the result to this attempt, source, target and version | The platform supplies a trusted RAM measurement. The draft checks echoed identity. The real verifier and target checks remain external |
| Lifecycle management | Restrict privileges by manufacturing, provisioned, locked and service states. Treat invalid state as a fault | Draft restores state, admits Locked only and requests RMA wipe. Manufacturing authority remains separate |
| Anti-rollback | Refuse lower security versions on every path. Preserve the prior floor during trial and publish only after health and recovery approval | Shared rollback and policy store. The platform must supply independent evidence of health and recovery eligibility |
| Protected policy storage | Recover the committed record before authorization. Detect invalid state, survive interruptions and prevent replay | Delayed two-bank protocol and selector. Protected physical media and anchor storage remain open |
| OTP interface | Bind immutable device configuration, root and backup key identifiers, production locks and permanent restrictions to a trusted read path | The optional [anchor reader](rot-anchors.md) checks sealed signing identities and retirement state. A [factory sequencer](rot-provision.md) handles initial identity programming. The [shared controller](rot-storage.md) arbitrates reading, provisioning and retirement. Physical programming and device configuration remain open. Confirm foundry capabilities before freezing fields |
| Memory protection | Keep unverified RAM non-executable. Prevent any master changing the approved mapping or executable bytes. Revoke fetch on loss of protection | CPU protection plus fabric, DMA, loader, alias, debug and prefetch controls. The wrapper consumes lock indications |
| Debug authorization | Deny invasive debug and test by default. Separate read-only diagnostics from halt, memory and scan privileges | Draft ties debug off. A future service flow needs physical authorization, explicit scope, expiry and wipe rules |
| Firmware signature verification | Authenticate canonical manifest bytes and a permitted signing identity. Enforce algorithm and key policy before release | The optional [reference verifier](rot-rom.md) demonstrates Ed25519 on RV32IMC. The optional [QMB1 profile](mldsa-boot.md) connects ML-DSA-65 hardware to the same policy gate |

**Integration package.** Supply the policy top, a minimal file list, an
example with explicit trust inputs, proof assumptions, simulated fault cases,
a reset and memory-access matrix and requirements for the trusted verifier
and storage. A complete product integration must identify every component
outside the wrapper that can authorize execution.

**Exit criterion.** A chip integration demonstrates authenticated boot on every supported
source with locked memory, controlled debug, recoverable
updates and persistent policy. Passing the lightweight fixture is the first
step toward that result.

### Quarc Crypto — cryptographic subsystem

**Consumer.** A chip that needs the entire RoT contract plus keys that stay
inside hardware. The existing [ML-KEM block plan](ip-block-plan.md) is a
component delivery within this program. Its v1 scope and schedule stay intact.
The complete **Crypto profile includes RoT** even when the cryptographic
accelerator is independently buildable. A platform with an existing Quarc
RoT supplies the same authority through a reviewed connection.

| Additional capability | Target design | Current starting point and acceptance |
| --- | --- | --- |
| ML-KEM | Generate keys and perform encapsulation and decapsulation within the private datapath. Deliver a session handle or private consumer connection | ML-KEM-768 loopback is simulated. Validate interoperability, error behavior, input lengths, resource use and private data isolation |
| ML-DSA | Verify firmware and service signatures. Add signing and key generation under distinct slot permissions when required | [ML-DSA-65 verification](mldsa-verify.md) runs standalone and in the optional signed boot profile. The [private signer](mldsa-sign.md) encloses one volatile key slot. The [managed profile](managed-sign.md) enforces supervisor grants. Caller authentication remains a platform responsibility |
| Hardware key slots | Bind valid state, key type, usage flags, origin, ownership and erase policy to each handle. Enforce every operation independently of the caller | Current slots are volatile. Define persistent key wrapping or re-provisioning, stale handle behavior and power-loss recovery before claiming durable custody |
| Entropy generation | Qualify a physical source, apply health checks and conditioning, seed and reseed the generator and stop dependent commands on failure | Keep a portable entropy port for v1. Characterize each platform source. Separate simulation stimuli from production entropy |
| Cryptographic acceleration | Provide bounded command submission, status, errors, interrupts and a private result path. Share Keccak, polynomial and memory resources only with explicit ownership and scrubbing | Existing SHA3, NTT and private KEM logic are starting points. Define arbitration, cancellation, completion and zeroization before sharing across security domains |

**Service boundary.** A caller supplies public inputs, an operation and a
handle. The enforcer checks lifecycle, caller authorization, slot policy,
input bounds, entropy health and availability before dispatch. Public results
may return through the command interface. Private keys and session material
stay on private paths. A consumer that needs authenticated encryption should
receive a session reference. Specify reset invalidation and teardown before
connecting that service. Do not expose raw session material to simplify a driver.

**Integration package and exit criterion.** Deliver an independently tested
service interface, driver examples, reference vectors, policy and error
tables, memory and entropy requirements, and proofs for command isolation.
Demonstrate the composed profile with boot gating, rejected commands, abort,
reset and wipe. Document leakage and fault evaluation separately from
functional correctness. Keep the existing private Ibex design while evaluating
whether a smaller adapter can meet identical enforcement requirements.

### Quarc SE — standalone secure element

**Consumer.** A host that needs the full Crypto configuration behind an
independent processor and device boundary. Preserve the dedicated Ibex,
locked PMP and the hardware key enforcer. A separate chip still requires
a trusted mechanism in the host to enforce boot decisions.

| Additional capability | Target design | Evidence required |
| --- | --- | --- |
| Dedicated security processor | Immutable startup, isolated command dispatcher, restricted firmware update and fault handling on a private Ibex | Boot traces, locked PMP readback, denied accesses, verified update and bounded fault response |
| Private memory | Separate ROM, execution RAM, scratch, slots and retained policy. Restrict CPU, host and test access by data class | Complete address and access matrix, integrity policy, residual-data checks after abort, reset and RMA |
| Secure host communication | Authenticate peers, derive session keys internally, protect ordering and freshness, close sessions on reset or fault | Interoperability vectors, replay rejection, teardown, resource limits and a reviewed protocol. The [hybrid channel](channel.md) has software-peer simulation and out-of-context FPGA timing evidence |
| External interfaces | Expose a bounded framed transport and minimal status. Keep board diagnostics out of production privilege paths | SystemVerilog SPI integration, driver and SDK, malformed input handling, timeouts, backpressure and version negotiation |
| Provisioning and device identity | Manufacture and enroll individual devices, separate release roots from device credentials, manage ownership, revocation and service return | Factory audit records, per-device checks, proof of key custody, interrupted provisioning recovery and terminal RMA wipe |
| Additional physical protections | Evaluate memory integrity, clock and power supervision, tamper alerts, masking, fault response and test isolation for the selected process | Characterized hardware across operating conditions, independent review and a documented response for each alert and failure mode |

**Integration package and exit criterion.** Deliver the complete chip top,
immutable and updateable firmware, provisioning tools, host SDK, reference
board and operational recovery procedures. Validate the complete device
from factory initialization through field updates, loss of power and return
for service.

### Implementation and integration split

| Capability | RoT | Crypto | SE |
| --- | --- | --- | --- |
| CPU and memory protection | Host CPU, immutable ROM, locked memory protection and system fabric enforcement | Private sequencer and locked PMP in current plan | Dedicated Ibex, PMP and private memory |
| Boot measurement | External trusted verifier over locked program RAM | Inherit RoT, platform supplies measurement in the v1 component plan | Fixed 32 KiB ROM and SHA3-256 today |
| Firmware signatures | Required for production, external verifier in draft | Optional ML-DSA-65 verification profile | Signed updates planned, ML-DSA-65 hardware goal |
| Lifecycle, rollback and debug | Shared policy, Locked only and debug off in draft | Inherit RoT and enforce per-slot permissions | Manufacturing prototype, lifecycle-gated KEM and rollback |
| Persistent state | Protected adapter required | Volatile slots today, separate durable key design if needed | Retained FPGA state today, protected storage required |
| Key establishment | Excluded from minimum profile | ML-KEM-768 | ML-KEM-768 and experimental hybrid channel |
| Entropy | No generator in the wrapper | Health-qualified input and conditioning plan | Physical source, health checks and DRBG under development |
| Host transport | Private signals, no host control port | APB4 mailbox and interrupt in reference SoC simulation | SPI and authenticated dispatcher planned |
| Device identity and attestation | Separate enterprise requirement | Possible signing service | Product goal requiring provisioning |
| Physical assurance | Integrator and process specific | Evaluate complete accelerator and memories | Evaluate complete device, package and board |

### Why these boundaries

| Integration option | What it buys | What it costs | Decision and reason to revisit |
| --- | --- | --- | --- |
| Independent product security stack | Local control and minimal initial dependencies | Two policies, update protocols, verification programs and maintenance histories | Revisit only if a portable boundary fails a measured requirement |
| Embedded RoT | One lifecycle and rollback implementation with local enforcement | Requires a trusted adapter, storage and verifier | Validate processor isolation, ROM size and deadlines first |
| Full embedded SE | Independent execution domain and private key operations | Additional CPU, memories, entropy, verification and power domains | Evaluate for isolated credentials, remote attestation or secure sessions with concrete requirements |
| External SE | Separate package and independent deployment | Board cost, authenticated link and an on-chip mechanism to enforce its decision | Consider for companion products. External approval alone cannot gate host fetches |

The business rationale is reuse across chips, smaller integration packages
and a common maintenance path. Cost, power and area savings remain hypotheses.
The first meaningful product demonstration is a second repository building a
pinned revision, enforcing its decisions and passing negative tests without
a local RTL fork.

## Shared architecture

```text
             protected lifecycle, anchors, revocations and floor
                                      |
                    +-----------------+-----------------+
                    |                                   |
             trusted verifier                    policy storage
                    |                                   |
                    +-------- Quarc policy RTL ---------+
                                      |
               +----------------------+----------------------+
               |                                             |
      execution authorization                       key operation policy
               |                                             |
      SoC adapter or SE boot path                  key enforcer and private slots
               |                                             |
      CPU fetch, bus and debug                    optional crypto and sessions
```

The diagram assigns responsibilities. It does not imply a common bus or
that every block is instantiated. Verification authenticates a release.
Policy decides whether the device may run it. The adapter enforces that
decision against every relevant master. Key policy separately decides
whether a particular operation on a particular slot is permitted. A valid
boot never grants blanket access to all keys.

### Engineering rules

- Quarc owns shared RTL, interface specifications, reference fixtures,
  assertions, proofs, test vectors, compatibility notes and versioned releases.
  Fixes to common modules land here first. The integrator owns its adapter, gates, ROM,
  reset domains, firmware tooling, device protocols and system tests.
- Use SystemVerilog for new synthesizable RTL. Keep conversion outputs in
  build directories. Preserve reviewed third-party sources and notices.
  Retire legacy Verilog only after migrating its users and matching behavior.
- Provide an explicit top and minimal source manifest for each supported
  configuration. Omit unused dependencies at elaboration. Avoid a run-time
  profile selector or a production switch that removes authentication.
- Keep host-visible diagnostics separate from authority. Expose status,
  reason and capabilities. Keep provisioning grants, approval events, storage
  programming, raw keys and session shares off ordinary host and application buses.
- A combined design has one authority for each policy domain. Specify the
  scope of each version counter, which component can change it and how
  consumers invalidate stale decisions. Avoid accidentally sharing a floor
  between independently released firmware components.
- Separate common logic from technology adapters for ROM, SRAM, NVM, clock,
  reset, entropy and debug. Record latency, initialization, endurance,
  error handling and physical assumptions for each adapter.
- Changes to a shared module require focused compatibility checks for all
  affected consumers. Keep the SE clock target at 25 MHz on ULX3S. Measure
  each integration at its own clock and process constraints.

## Ownership and change control

| Work item | Decision owner | Required evidence or agreement |
| --- | --- | --- |
| Policy invariants, lifecycle encoding and RoT ports | Quarc | Interface document, example, unit tests and assertion coverage |
| Boot source order, watchdogs, transport and retry limits | Integrator | End-to-end boot traces and bounded recovery |
| CPU isolation, PMP map, DMA, debug and memory aliases | Integrating SoC | Access matrix and tests for each master before and after release |
| Manifest, release policy, root rotation and recovery eligibility | Integrator | Signed-byte specification, interoperability vectors and interrupted-update cases |
| Technology-specific storage and manufacturing | Platform team with Quarc | Device guarantees, factory sequence, independent readback and power-cut evidence |
| Crypto engine, slot permissions and private session API | Quarc | Functional vectors, rejection tests, erasure checks and integration evidence |
| Profile release | Quarc | Exact revision, compatibility statement, artifacts, known gaps and review record |
| Product release | Integrating product | Pinned dependency and its own complete security evidence |

A downstream team may propose a new capability with a concrete use case,
threat, interface cost and test. Place it in shared RTL when it represents a
common security invariant. Keep loader policy, board pin maps, image formats
and product-specific deadlines in the consuming product. Review any change
that expands the trusted computing base or adds a privilege path explicitly.

## Delivery sequence

| Milestone | Work | Exit evidence |
| --- | --- | --- |
| F0, documented | Family scope, decisions, draft RoT and focused fixture | [Draft evidence](rot.md#focused-evidence) and [transaction trace](rot-handoff.md) |
| F1, next | Interface review of reset, ROM entry, trusted verdict, health, storage and recovery contracts | Quarc publishes signal ownership, examples, failure behavior and unresolved assumptions |
| F2 | Reference integration with synthetic inputs | No unauthorized fetch or post-measurement write across all loaders, resets and debug states. Independent timeout and retry traces |
| F3 | Reference verifier and documented verdict encoding | Synthetic signed vectors, target binding, rollback rejection and resource measurements |
| F4 | Provisioning, protected storage, revocation and field recovery | Cold-boot and power-cut evidence on selected storage, recovery through key change and service procedures |
| F5 | Product qualification | Matched synthesis, operating corners, system regression, physical tests and documented residual risks |

The active milestone is SE integration, using the
[RoT draft.2 handoff](rot-package.md#board-independent-baseline-and-hardware-handoff)
and [Crypto v0.1 evaluation baseline](crypto-baseline.md).
Develop firmware and host software alongside the SE interfaces.
Track physical qualification separately for each product.

Crypto continues with the [existing milestones](ip-block-plan.md#milestones)
for the key enforcer, accelerator, mailbox and evidence. SE continues with
its [roadmap](roadmap.md) for private operations, channel, signatures,
provisioning and board validation. Share the storage and release-policy work.

## Release and support policy

The [RoT evaluation archive](rot-package.md) packages the core and optional
storage controller with separate compile lists. Its draft identifier is
independent of release tags and the firmware rollback floor.

The [Crypto evaluation archive](crypto-package.md) ships the current
fixed-ROM reference configuration, private service firmware, APB example,
proofs and a pinned external Ibex dependency. Its scope is narrower than
the complete Crypto profile described above.

Use independent profile versions. Proposed first RoT tag is `rot-v0.1.0`.
It has not been issued. A versioned module name identifies a port family.
The draft can still change before stabilization. After stabilization use a
new major for incompatible semantics, reset behavior or ports. Document
compatible additions and fixes in release notes. Version storage records,
signed image formats, host APIs and firmware security floors independently.
A patch to RTL does not itself justify permanently raising a device floor.

Each release should include the source manifest, tool versions, reproducible
commands, reference wiring, parameters, clock and reset assumptions, tests,
proof scope, integration obligations, known errata and license notices.
Record the commit, tag and artifact checksums. Each integrator pins the full reviewed
commit and tests upgrades in its own CI. Track affected revisions and
profiles when an issue is reported. Issue a regression and migration note
with a fix. A software rollback must remain within device policy.

Preserve [CERN-OHL-P-2.0](../LICENSE-HARDWARE) for Quarc RTL and gateware
and [Apache-2.0](../LICENSE) for documentation, testbenches, tools and firmware.
Retain upstream notices. The earlier Crypto plan's possible license change
remains a proposal. This strategy changes no licenses.

## Measuring success

Compare matched builds of a baseline, baseline plus policy, baseline plus verifier and
a larger crypto configuration only when justified. Hold the processor,
memory macros, libraries, timing constraints, tool versions and workloads
constant. Report logic, RAM, ROM, scratch space, frequency, slack, startup
time, update time, active energy, idle power and verification coverage.
Include the adapter and the boot-time cost of loading and locking memory.
Record which measurements come from simulation, routing or physical hardware.

The historical SE build at `e4880db` met a 25 MHz ULX3S constraint at 26.02
and 26.38 MHz for two placements. Those figures belong to the SE prototype.
The [embedded FPGA comparison](rot-ecp5.md) measures policy and signing-anchor logic in isolation. The [SKY130 HD flow](rot-asic.md) targets the policy core. Full-chip ASIC area, speed, energy and silicon security remain unmeasured. No profile
inherits certification, resistance to physical attacks or production readiness
from another profile's test results.
