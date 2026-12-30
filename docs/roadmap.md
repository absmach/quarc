# Secure element roadmap

The active milestone is SE integration, using the
[RoT draft.2 handoff](rot-package.md#board-independent-baseline-and-hardware-handoff)
and [Crypto v0.1 evaluation baseline](crypto-baseline.md).
Develop firmware and host software alongside the SE interfaces.
Track physical qualification separately for each product.

See the [IP release plan](release-plan.md) for milestones and exit criteria.

This roadmap covers the standalone SE product, which incorporates Crypto
and RoT. See the [IP family strategy](ip-family.md) for portfolio decisions
and the [embedded RoT contract](rot.md) for the CPU-independent interface.
The SE uses the same policy primitives with its own boot sequence.

## Standalone SE integration

- [x] Define the [integration sequence](se-integration.md) and bind the
  platform admission gate to Ibex alerts, boot confirmation, policy and
  lifecycle. Prove the gate and test Locked, Manufacturing, corrupt
  storage and rejected-image boots with Ibex.
- [x] Connect the [hardware command controller](se-integration.md#hardware-command-dispatch)
  behind SE admission. Verify Locked-state encapsulation, CPU access
  denial, transition revocation and alert cleanup in simulation.
- [x] Define [SPI v1](se-spi.md) and verify the standalone SystemVerilog
  transport with a Python host.
- [x] Verify [authenticated status over SPI](se-spi.md#authenticated-status)
  after channel confirmation. Test invalid tags, replay, unknown commands,
  lifecycle denial, grant withdrawal and session teardown.
- [x] Carry [negotiation over SPI](se-spi.md#negotiation-over-spi)
  and test the complete host exchange with the hardware channel.
- [x] Bind platform eligibility to [volatile enrollment and session grants](se-integration.md#se-host-profile).
  Verify Manufacturing isolation and an Ibex alert with a pending SPI reply.
- [x] Coordinate [host alerts and cleanup](se-integration.md#host-alerts-and-cleanup)
  across five channel clients. Test stalled cleanup, escalation and reauthorization.
- [x] Hold Ibex in reset through [RAM overwrite and readback](se-integration.md#processor-reset-and-verified-ram-cleanup).
  Verify RMA acknowledgement, policy retention, fresh measured boot and PMP after restart.
- [x] Enable Ibex pipeline reset in the host build and verify cleanup of both
  CPU SHA-3 shares and all 512 CPU NTT coefficients.
- [x] Verify both copies of the separate [warm-reset key slot](key-slots.md)
  by readback and propagate failure to the FPGA supervisor.
- [x] Overwrite and verify both [encrypted F-RAM record banks](guides/ulx3s-crypto.md#encrypted-spi-f-ram-board-profile)
  in the separate lab profile. Restart interrupted sweeps on cold reset.
- [x] Require a [fresh storage acknowledgement](se-integration.md#storage-cleanup-interface)
  for storage-enabled host builds. Verify ordinary cleanup and RMA retirement
  with a simulated backend and prove acknowledgement sequencing.
- [x] Match enrollment to the generated ML-DSA public key digest. Require
  matching owner, device and peer pins from the [protected record port](se-integration.md#enrollment-record)
  in storage-enabled builds. Verify both profiles with arbitrary inputs.
- [ ] Connect a protected backend with authenticated recovery, working-key
  cleanup and restartable retirement. Test interruption across cold boots.
- [ ] Authenticate durable enrollment and bind it to protected owner storage.

## ASIC implementation

- [x] Route the [RoT policy core](rot-asic.md) on SKY130 HD at 25 MHz.
  Verify mapped reset, lifecycle state preservation, extracted timing, DRC and LVS.
- [x] Meet 25 MHz across [five SKY130 HD cell corners](rot-corners.md)
  with the same extracted interconnect and repeat physical checks.
- [x] Route the [managed policy block](rot-managed-asic.md) with factory
  initialization and a shared protected storage port. Verify five cell
  corners at 25 MHz, logic equivalence, DRC and LVS.
- [x] Route the [SPI NOR controller](rot-nor-asic.md) at 25 MHz across
  five cell corners. Check mapped reset and pin behavior, logic equivalence,
  DRC and LVS.
- [x] Connect managed policy, NOR, slots and a 64-word staging window
  in one [CPU-independent top](rot-combined.md). Check signed recovery
  and a fresh SPI boot with the [reference host](rot-boot.md#combined-controller-on-ibex).
- [x] Route the [combined boot controller](rot-combined-asic.md) on
  SKY130 HD. Verify 25 MHz across five cell corners, reset isolation,
  logic equivalence, DRC and LVS.
- [x] Route the [policy counter and F-RAM interface](policy-counter-asic.md)
  on SKY130 HD and check 25 MHz across five cell corners, equivalence,
  design rules and connectivity.
- [x] Bind all 13 large arrays to 43 SRAMs in the 32 KiB SE profile and
  [place the macros in OpenROAD](se-silicon.md#openroad-macro-floorplan).
- [x] Check [supply connectivity and standard-cell placement](se-silicon.md#power-placement-and-clock-tree),
  synthesize the SE clock tree and repair hold with placement parasitics.
- [x] Compare [wider SRAM channels and local address buffers](se-silicon.md#wider-sram-channels)
  at fixed memory capacity and 25 MHz. Retain the original layout after
  overflow doubled in the alternate layout.
- [x] [Compare SRAM address driver placement](se-silicon.md#placing-buffers-beside-the-address-pins)
  through global routing. Nearest-edge placement reduced address transition
  violations from 470 to 175 at 25 MHz.
- [ ] Reserve perimeter rows for full-width address drivers and measure
  pin distances, electrical violations and met2 overflow.
- [ ] Resolve routing congestion and electrical violations. Confirm the
  user window, qualify the SRAMs and check routed timing before shuttle selection.
- [x] Prototype [2 KiB SRAM staging](rot-sram.md) and replay the mapped
  controller against the OpenRAM model.
- [x] Replace the overlapping SRAM supply pads with a native 512×32
  macro. Check physical supply connectivity and typical-corner timing
  after clock-tree synthesis and global routing at 25 MHz.
- [x] Complete detailed routing, antenna repair, logic equivalence and
  extracted timing at 25 MHz with the typical SRAM library.
- [x] Run full Magic DRC and Netgen device comparison on the standalone
  SRAM. The flattened topology matches, but PFET dimensions differ.
- [ ] Resolve the SRAM design-rule and PFET discrepancies with the
  provider and repeat macro and merged-block qualification.
  Check additional timing corners and size it for production firmware.
- [ ] Integrate protected policy memory, signing key authorization and
  the verifier into the physical build.
- [ ] Qualify interconnect corners and integration budgets. Measure
  Crypto and SE separately.

## Baseline at `a71986b`

The active SoC uses SystemVerilog, Ibex with 16 locked PMP regions, bus
faults, a hardware key usage enforcer and a private ML-KEM-768 engine.
Key generation, encapsulation and decapsulation have passed simulation.
The ULX3S ECP5-85K design routed at 26.95 MHz against a 25 MHz constraint.
The bitstream boots the banner ROM. Physical board validation is pending.

The [slot policy](key-slots.md) is a prototype. Slots are volatile, slot
zero is reserved, and sessions end on private wires. The independent C
reference handles shares in CPU RAM. Keep it out of the trusted key path.
The [security comparison](security-comparison.md) tracks wider design gaps.

## 1. Root of trust and SystemVerilog migration

- [x] Replace the lifecycle and rollback stubs with standalone SystemVerilog
  policy blocks. Test command permissions, transitions and warm reset.
- [x] Prove bus decode and lifecycle isolation. Route the Manufacturing
  build at 25 MHz (26.55 MHz achieved).
- [x] Prove monotonic recovery in the standalone [policy store](policy-store.md)
  with retained banks, torn writes and an atomic selector.
- [x] Connect the FPGA retention model to boot, confirmation and lifecycle.
  Gate key access during recovery and wait for private KEM wipe on RMA.
  Both routes met 25 MHz. The default route reached 26.02 MHz and
  `--seed 2` reached 26.38 MHz on the same synthesized design.
- [x] Provide a [protected NVM word interface](policy-nvm.md) for the RoT
  and exercise interrupted publication against a retained memory model.
- [x] Add an optional [private media controller](policy-nvm.md#private-media-controller)
  with address tags, integrity checks and reset drain.
- [x] Exercise the [SPI F-RAM backend](policy-fram.md) with the managed RoT
  and a pin model at 30 simulated power interruption points.
- [x] Add an [OTP floor log](policy-counter.md) for Locked runtime, test
  replay with modeled OTP and route the storage block on ECP5.
- [x] Add a [runtime OTP macro adapter](policy-counter.md#runtime-macro-adapter).
  Test blank-only programming, permission loss, readback and reset drain
  with the managed RoT, modeled OTP and SPI F-RAM.
- [x] Run [signed boot with an OTP floor](rot-boot.md#signed-boot-with-an-otp-floor)
  on simulated Ibex with SPI F-RAM and NOR. Verify A before the append,
  B after publication, recovery with erased or torn journal B, and halt
  on stale policy media. The separate managed counter test covers 19
  reset points during floor publication.
- [x] Integrate the [ULX3S standalone SE storage fixture](guides/ulx3s-policy.md)
  and simulate Ibex boot, warm recovery and rejection of replayed media.
  The full lab bitstream routed at 26.99 MHz with +2.95 ns slack at 25 MHz.
- [ ] Verify SPI waveforms, UART startup and fail-closed behavior on a
  physical ULX3S with a dedicated FM25V02A.
- [ ] Bind the controller to protected rewritable NVM and qualify atomic
  selection, brownout recovery, endurance and replay protection.
- [x] Initialize blank policy media under external factory authority and
  exercise [signed release and recovery verification](rot-recovery.md)
  through retained floor publication in the reference fixture.
- [x] Add a [volatile image window](rot-image.md) with bounded loading,
  immutable readback and separate verifier and application permissions.
- [x] Exercise [A/B installation](rot-slots.md) and reset recovery over a
  retained logical word port with modeled confirmation.
- [x] Demonstrate [signed trial boot](rot-boot.md) from both modeled
  slots with the managed policy port and a real Ibex instruction stream
  in simulation. Reject signature, payload and version failures.
- [x] Configure and read back Ibex PMP in the [reference host](rot-boot.md).
  Wipe scratch, enter user mode without resetting PMP and check that
  a private scratch read never reaches the bus.
- [ ] Qualify the host protection signal, trap handling and fault recovery
  without simulation-only access to the processor's internal registers.
- [x] Bind a [trial watchdog](rot-health.md) to a supervisor decision.
  In the [reference host](rot-boot.md#installation-and-confirmation), verify a
  separate recovery image, confirm a release and restore floor and slot
  after cold reset using retained word models.
- [x] Boot the restored slot and authenticate independent recovery
  [on Ibex](rot-boot.md#cold-boot-and-interrupted-publication) after a
  simulated interruption between floor and slot publication. Sweep all
  [144 modeled reset cases](rot-fallback.md#reset-sweep).
- [x] Simulate [authorized repair](rot-repair.md) from authenticated
  recovery. Exercise interrupted writes and verify a fresh Ibex boot
  from the repaired slot without lowering the floor.
- [x] Integrate the [flash adapter and diagnostic supervisor](rot-platform.md)
  in the reset fixture. Exercise 201 interrupted repair commands before
  durable acknowledgement and verify the original slot survives.
- [x] Simulate the [SPI NOR backend](rot-nor.md) at the pins and check
  interrupted selector publication in both directions. Prove sector bounds
  and record encoding under monotonic partial bit changes.
- [x] Run [authenticated repair over SPI](rot-boot.md#firmware-storage-over-spi)
  with the Ibex verifier. Reject the obsolete image, replace the interrupted
  journal entry and cold boot the signed release from the pin-level model.
- [ ] Qualify repair with a trusted platform supervisor and persistent
  storage, including physical power loss during programming and erase.
- [ ] Integrate durable slots and an independent platform health supervisor.
  Verify interrupted installation across physical power loss.
- [ ] Connect a trusted provisioning path, device root and physical protected storage.
  Prove a cold boot cannot restore
  manufacturing privileges or a lower firmware version.
- [x] Gate KEM commands at the KUE, enforce read-only lifecycle status
  and test session revocation and RMA wiping through the Ibex loopback.
- [ ] Gate the update and host paths. Require authenticated
  transitions, quiescent clients and an acknowledged wipe of slots, sessions
  and working memories on RMA. Test direct MMIO as well as host commands.
- [x] [Verify the fixed ROM](boot.md) before instruction fetch and bind
  confirmation to its measured version after PMP setup. The earlier ROM-only
  Manufacturing build routed at 26.31 MHz against the 25 MHz constraint.
  A second run with `--seed 2` reached 25.21 MHz on the same netlist.
- [ ] Add an immutable signature verifier and a signed image format. Verify the
  header and image before execution. Bind confirmation to that image. Test
  bad signatures, old images, interrupted updates and recovery. Integrate
  the [optional signed boot profile](mldsa-boot.md) into SE.
- [ ] Lock down debug and test access by lifecycle. Route faults to a
  central alert controller with defined wipe, halt and recovery behavior.
- [x] Prove the locked PMP access map and CSR persistence. Check the
  [compiled Crypto ROM](crypto-mailbox.md) before its confirmation store.
- [ ] Prove confirmation ordering through the integrated processor and
  bus, including trap paths. Repeat SoC and 25 MHz checks after integration.
- [x] [Migrate the standalone SHAKE256 generator and verify the private
  entropy handshake](crypto-first.md#c1--entropy-and-generator-status).
- [x] Check the [default reseed interval](crypto-random.md#reproduction)
  against an independent reference, including stalls and a stuck source.
- [x] Integrate the optional [private HMAC_DRBG path](crypto-random.md),
  check published vectors, simulate entropy alarms on a live session and
  route the standalone generator at 25 MHz.
- [x] Verify the integrated [ULX3S Crypto loopback](guides/ulx3s-crypto.md)
  with HMAC_DRBG at 25 MHz (seed 1, +5.38 ns slack).
- [x] [Recover a private ML-KEM slot across a same-grant warm reboot](guides/ulx3s-crypto.md#retained-key-board-profile)
  in the Crypto loopback at 25 MHz (seed 1, +5.00 ns slack). Simulate
  lifecycle, watchdog and entropy
  alarm cleanup, including both retained copies.
- [x] Simulate [encrypted ML-KEM key records](key-record.md) with a
  modeled device key and rollback-protected metadata. Check interrupted
  writes, publication, replay rejection and authenticated restore.
- [x] [Connect record recovery to the private enforcer](key-record.md#private-ml-kem-integration)
  and check ML-KEM decapsulation after simulated power loss.
- [x] Connect the private service to an [FM25V02A backend](guides/ulx3s-crypto.md#encrypted-spi-f-ram-board-profile)
  and verify key recovery through SPI after a same-grant warm reboot.
- [x] [Provision and recover the key and metadata through a private OTP port](key-record.md#cold-recovery-with-a-private-otp-partition).
  Check cold reset, recovery, failed programming, retirement and exhaustion
  against a simulated OTP array and SPI F-RAM.
- [x] [Rotate a persistent key for the same owner](key-record.md#same-owner-rotation).
  Withdraw rotation permission before publication and cut power after
  readback. Restore the original key, retry with a fresh ticket and
  reject the stale handle after cold reset.
- [x] [Revoke the OTP partition independently of the ticket log](key-record.md#permanent-partition-revocation)
  and test interruption and reboot with the log full in simulation.
- [x] [Use published RMA policy to retry revocation](key-record.md#managed-lifecycle-and-durable-revocation-intent)
  after simulated power loss before the first fuse bit changes.
- [x] [Coordinate lifecycle wipe acknowledgement](key-record.md#coordinated-lifecycle-wipe)
  with verified OTP revocation and volatile Crypto cleanup in simulation.
- [x] Add a [managed ULX3S self-test](guides/ulx3s-crypto.md#managed-ml-kem-lifecycle-self-test)
  with simulated write-once storage and external SPI F-RAM.
- [ ] Bind a physical OTP macro and rollback-protected lifecycle storage,
  qualify power-loss behavior and validate memory erasure on hardware.
- [x] Build the isolated [ULX3S raw noise recorder](guides/ulx3s-entropy.md)
  and verify framing, sample order and host diagnostics.
- [ ] Run the image on hardware and measure physical entropy before
  selecting the production configuration.
- [ ] Migrate or retire the remaining handwritten Verilog. Track the SPI
  slave with the channel and ML-DSA with signing. Move regression users of the old Keccak, SHA-3, sampling,
  SHAKE sampler and ML-KEM controller, codec and compressor to tested
  SystemVerilog equivalents before deletion. Keep generated sv2v output
  separate from design sources. Update the cape and its tests together.

## 2. Host channel

- [ ] Implement the SystemVerilog SPI transport, authenticated dispatcher and
  host SDK. Exercise every command in each lifecycle state.
- [x] Implement [AES-256-GCM packets](gcm.md) with separate AAD,
  authenticated release, abort cleanup and transmit nonce sequencing.
- [x] Verify standalone [X25519](x25519.md) public key generation and
  private agreement, including all-zero rejection and grant withdrawal.
- [x] Verify the standalone [private session slot](session.md) with
  provisional HKDF-SHA-256 derivation and revocable handles.
- [x] Bind [session packets](session-packets.md) to the slot and verify
  replay rejection, cancellation and teardown with a software peer.
- [x] Exercise live ML-KEM and X25519 with a [pinned peer proof](handshake.md)
  and decrypt a software peer command in simulation.
- [x] Bind the KEM public key and ciphertext directly to accepted words,
  source scalars from private HMAC_DRBG and enforce a negotiation timeout.
- [x] Exercise [QuarcH02](channel.md) device signatures, directional key
  confirmation and application gating with the volatile signer.
- [x] Reduce [X25519](x25519.md) to one 17-bit multiplier and distributed
  memory, prove memory erasure and recheck the complete software peer
  exchange. The packed channel fell from 68,139 to 61,626 logic cells.
- [x] Separate the loaded signer's exchange authorization, prove its
  relationship to key validity and test policy revocation after capture.
  The 62,946-cell build placed at an estimated 26.45 MHz.
- [x] Close [full channel timing](channel.md#ecp5-integration-measurements)
  out of context on ECP5-85K. Seed 1 routed at 30.95 MHz with +7.69 ns
  slack at 25 MHz.
- [x] Bound each application packet with a watchdog. Check input and
  output stalls, replay, serial consumption, deadline-edge completion and
  teardown. The updated service routed at 28.69 MHz (+5.14 ns at 25 MHz).
- [x] Package the [standalone channel](crypto-package.md#standalone-authenticated-channel)
  and verify a clean extraction with lint, nine control proofs, eight
  channel scenarios and software-peer checks without Ibex or firmware.
- [x] Verify encrypted application traffic in both directions. Check
  invalid handle rejection and policy withdrawal during stalled plaintext.
- [x] Run a [live Python host](channel.md#experimental-python-host) against
  the public RTL ports with fresh host keys and a pinned test identity.
  Exercise mutual confirmation and encrypted application traffic.
- [ ] Complete independent protocol review, durable identity enrollment
  and integrated CPU and host isolation tests before deployment.

## 3. ML-DSA-65

- [x] Build the [standalone pure ML-DSA-65 verifier](mldsa-verify.md).
  Check external verification vectors, independent OpenSSL signatures,
  malformed inputs, cancellation and reset.
- [x] Connect [ML-DSA verification to the RoT execution gate](mldsa-boot.md).
  Measure locked RAM, check the signer's source role, enforce revocation
  and test rollback after confirmation.
- [x] Authenticate recovery in a second locked QMB1 window and bind its
  signed version to the same attempt before committing a new floor.
- [x] Connect [dual-image signer evidence](mldsa-boot.md#signing-key-retirement-evidence)
  to the retirement controller in simulation. Resume interrupted factory
  enrollment, seal the anchors and reject a valid signature from the
  retired primary after cold reset. Confirm that the backup still boots.
- [x] Bind verified retirement evidence to a held maintenance grant in
  the [hardware supervisor](rot-storage.md#retirement-supervisor).
  Check isolation, policy, media epoch and fresh anchors through readback.
- [x] Authenticate a [QMR1 retirement job](mldsa-boot.md#qmr1-retirement-authorization)
  with the existing ML-DSA verifier. Block writes to both slots and the
  selector and reject a request signed for another challenge.
- [ ] Qualify challenge freshness, immutable authority provisioning and
  write exclusion on the platform adapter, including resets and DMA.
- [ ] Validate signed boot and fallback with a physical storage adapter.
  Check persistent protection and power interruption during publication.
- [x] Implement [ML-DSA-65 key generation](mldsa-keygen.md) with a
  volatile expanded slot and OpenSSL byte comparisons.
- [x] Integrate the key generator into a [private signer](mldsa-sign.md).
  Confine expanded key reads to signing, scrub working RAM and compare
  signatures with OpenSSL.
- [x] Connect the [managed signing service](managed-sign.md) to private
  randomness and trusted owner grants. Verify signatures before release
  and test rejection, cancellation and erasure.
- [x] Measure standalone managed signing area. Check the optional shared
  SHAKE configuration against the dedicated build and OpenSSL.
- [x] Complete the [shared ECP5 route](managed-sign.md#routed-result)
  at 25 MHz. The standalone service reached 28.36 MHz and +4.74 ns slack.
- [x] Bind the [optional Crypto signer](managed-sign.md#crypto-soc-integration)
  to SoC boot confirmation, lifecycle and trusted fabric grants. Check
  KEM coexistence, OpenSSL interoperability and RMA during message intake.
- [x] Measure [combined FPGA resources](managed-sign.md#combined-fpga-capacity). The first build exceeded capacity by 2,070 logic cells.
- [x] Compact both random generators and repeat packing. The combined
  profile uses 79,512 of 83,640 logic cells with separate generator state.
- [x] Save a [diagnostic placement](managed-sign.md#congestion-diagnostic)
  and identify the estimated Ibex to boot ROM path. Unrefined placement
  estimates 14.14 MHz. Routing was interrupted with congestion unresolved.
- [x] Compare [lane-serial SHAKE](managed-sign.md#lane-serial-shake-experiment)
  with the parallel signer. Combined use fell to 90.3% and the unrefined
  estimate rose to 15.97 MHz. The Ibex to ROM path remains longest.
- [x] Prove and simulate [registered instruction fetch](managed-sign.md#registered-instruction-fetch).
  ROM RSTA improved to 21.332 ns. Ibex writeback now limits the estimate
  to 15.36 MHz. Keep direct fetch as the default.
- [x] Compare [Ibex placement locality](managed-sign.md#ibex-placement-locality)
  across seeds with both fetch options. Best unrefined estimate was
  16.45 MHz. Region effects varied by seed. Keep constraints opt-in.
- [x] Reuse [polynomial arithmetic](managed-sign.md#polynomial-datapath-reuse)
  within each ML-DSA engine. Standalone logic fell from 1,320 to 1,014
  cells with the same cycle schedule and private memories.
- [x] Reuse [digest registers](managed-sign.md#signing-digest-storage) and
  [signature RAM](managed-sign.md#challenge-storage). The combined direct-fetch
  build reached 85.5% of ECP5-85K logic.
- [x] [Stream the key header](managed-sign.md#streaming-the-key-header) from
  the existing slot. Combined logic fell to 69,392 cells and signing
  saved 256 cycles per request.
- [x] [Recheck placement after storage reuse](managed-sign.md#timing-after-storage-reuse).
  nextpnr estimates 19.11 MHz. The SDF estimates 19.07 MHz and the
  strict cross-check remains unresolved.
- [x] Complete [refined direct fetch](managed-sign.md#refined-direct-fetch).
  The estimate rose to 20.77 MHz. The independent SDF gives 20.48 MHz
  and 412 late setup pins. The Ibex region slowed the quick trial.
- [x] Compare [refined registered fetch](managed-sign.md#refined-registered-fetch).
  The estimate rose to 21.85 MHz. The SDF gives 21.32 MHz with all
  1,042 late pins tracing back to the policy-bank selector.
- [x] Evaluate [parallel policy checks](managed-sign.md#parallel-policy-comparison-trial).
  The bottleneck moved to the recovered policy register. Keep the
  original RTL and the new live-key revocation and wipe tests.
- [x] Simplify the [DRBG shift enable](managed-sign.md#drbg-shift-enable).
  Both generators retain immediate revocation and next-clock erasure.
  All result enable and clear pins met the unrefined 40 ns budget.
- [x] Complete [parallel registered-fetch refinement](managed-sign.md#parallel-refinement-with-the-simplified-shift-enable).
  The estimate reached 23.41 MHz with 17 late setup pins.
- [x] Export delays during placement. The new SDF passes the strict
  clock comparison. Re-exporting the same checkpoint changed timing.
- [x] Locate the [routing hotspot and prove shared PMP comparisons](managed-sign.md#routing-congestion-and-pmp-comparator-sharing).
  The isolated PMP pack saved 1,116 logic cells. The baseline route stalled.
- [x] Compare shared TOR bounds in the registered-fetch SoC. Locked boot,
  equivalence, map, lock and revocation tests passed. The integrated pack
  saved 4,433 cells and pass 18 congestion fell from 1,132 wires to 212.
- [x] Verify the [combined design at 25 MHz after routing](managed-sign.md#combined-routed-timing).
  Seed 1 reached 25.09 MHz out of context with 0.148 ns of setup slack.
- [x] Move the low-part check to workspace readback and route the
  [combined ULX3S fixture](guides/ulx3s-crypto.md#signing-image-timing).
  Seed 1 reached 27.81 MHz with 4.04 ns slack. The critical path moved
  to Ibex. Explicit wipe, policy revocation and fault tests passed.
- [ ] Run the KEM and signing fixture on a physical ULX3S and record the
  image checksum, board revision, LED sequence and time to completion.
- [x] Connect a [one-shot authenticated supervisor](managed-sign.md#one-shot-authenticated-signing)
  to the standalone managed signer. Reuse its verifier for approval
  and response checking. OpenSSL and revocation tests passed. The
  standalone profile routed at 34.51 MHz on ECP5-85K.
- [x] Integrate the [authenticated Crypto SoC](managed-sign.md#authenticated-crypto-soc)
  with sealed platform inputs and a cold-domain grant counter. Prove
  issuance and retirement. Test signed responses, replay and warm abort.
- [x] Close [authenticated SoC timing](managed-sign.md#masked-pmp-comparison)
  at 25 MHz out of context. Seed 1 reached 27.09 MHz with +3.08 ns
  slack. The masked PMP comparison passed equivalence, lock and map
  proofs. OpenSSL verification and immediate retirement passed.
- [x] Build the [authenticated ULX3S fixture](guides/ulx3s-crypto.md#authenticated-signing-fixture).
  Seed 1 reached 26.31 MHz with +1.99 ns slack. Simulation verified
  a signed response, invalid proof rejection and live-key alarm cleanup.
- [ ] Run the authenticated image on ULX3S and record hashes, board
  revision, LED sequence and elapsed time. Exercise replay and revocation
  on hardware with a controller capable of varying the request and grant.
- [ ] Bind the sealed inputs to protected storage and a device-specific
  fresh boot nonce source. Test power loss, lock loss and retirement on
  hardware before relying on cross-boot replay protection.

## 4. Physical validation

- [ ] Bring up the ULX3S banner and run the private ML-KEM loopback on the
  board. Record firmware, tool versions, clock, UART output and results.
  Track BeagleV-Fire basemul timing separately.
- [ ] Characterize the ring source and conditioner across operating
  conditions. Verify the response to health failures on the board.
- [ ] Evaluate leakage and fault response on the integrated hardware,
  including reset, brownout, tamper, failed authentication and key erasure.
  Require measured evidence before trusting the prototype with production keys.
