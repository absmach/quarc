# Secure element roadmap

This roadmap covers the standalone SE product, which incorporates Crypto
and RoT. See the [IP family strategy](ip-family.md) for portfolio decisions
and the [embedded RoT contract](rot.md) for the CPU-independent interface.
The SE uses the same policy primitives with its own boot sequence.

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
- [ ] Connect a trusted provisioning path, device root and protected storage.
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
  bad signatures, old images, interrupted updates and recovery. Hardware
  verification depends on the ML-DSA work below.
- [ ] Lock down debug and test access by lifecycle. Route faults to a
  central alert controller with defined wipe, halt and recovery behavior.
- [ ] Complete the PMP proof and repeat the SoC and 25 MHz checks
  after integration. Preserve Ibex, PMP and hardware slot enforcement.
- [ ] Migrate or retire the remaining handwritten Verilog. Track the SPI
  slave with the channel, ML-DSA with signing, and the DRBG with entropy
  validation. Move regression users of the old Keccak, SHA-3, sampling,
  SHAKE sampler and ML-KEM controller, codec and compressor to tested
  SystemVerilog equivalents before deletion. Keep generated sv2v output
  separate from design sources. Update the cape and its tests together.

## 2. Host channel

- [ ] Implement the SystemVerilog SPI transport, authenticated dispatcher and
  host SDK. Exercise every command in each lifecycle state.
- [ ] Connect the private session to key derivation and authenticated
  encryption. Implement the planned hybrid ML-KEM and X25519 handshake,
  AES-GCM, replay protection, and session teardown. Test that neither CPU
  nor host can read raw session keys.

## 3. ML-DSA-65

- [ ] Build hardware verification for boot, then signing and key generation.
  Enforce signing-only slots and scrub temporary state. Cross-check vectors
  and measure timing and area for the complete SoC.

## 4. Physical validation

- [ ] Bring up the ULX3S banner and run the private ML-KEM loopback on the
  board. Record firmware, tool versions, clock, UART output and results.
  Track BeagleV-Fire basemul timing separately.
- [ ] Characterize the ring source and conditioner across operating
  conditions. Verify the response to health failures on the board.
- [ ] Evaluate leakage and fault response on the integrated hardware,
  including reset, brownout, tamper, failed authentication and key erasure.
  Require measured evidence before trusting the prototype with production keys.
