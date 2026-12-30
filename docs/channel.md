# QuarcH02 authenticated channel

[quarc_channel_service](../rtl/crypto/quarc_channel_service.sv) is a
CPU-independent evaluation top for one volatile session. It connects
the [channel controller](../rtl/crypto/quarc_channel.sv), an exclusive
[ephemeral ML-KEM adapter](../rtl/crypto/quarc_channel_kem.sv) and the
[managed ML-DSA signer](managed-sign.md). There is no raw session key
port on the service. This profile is experimental. It does not implement
Noise or TLS and has no interoperability claim with either protocol.

## Hardware configuration

The service targets define `QUARC_CHANNEL_SHARED` and
`QUARC_SIGN_LANE_XOF`. Peer verification borrows the managed signer's
ML-DSA verifier while the signing slot is loaded and idle. The verifier
erases its workspace before another operation. The managed signer
checks its own response separately before release. Both operations
share the lane-serial SHAKE datapath. The two checks therefore have
common hardware fault risk. The profile is separate from the
`QUARC_SIGN_AUTH` supervisor build.

In the shared service, `parked_key` authorizes KEM traffic and the peer
handshake only while the managed signer is in `Loaded` with a valid,
fault-free key. The [signer proof](../formal/channel_sign.sby) checks
this equivalence. The [channel proof](../formal/channel.sby) relies on
the implication that a parked key is valid and fault-free. It checks
that loss of channel authorization also stops the exchange. This keeps
the signature RAM parity and framing checks, which are inactive in
`Loaded`, out of the exchange grant. The full signer alarm continues
to gate signing and packet release. No authorization delay was added.

The KEM binding, signed transcript and HKDF use one SHA-256 compression
engine in sequence. An owner receives the digest only in its assigned
phase. The engine is cleared between phases and after derivation.
The random generators have separate private hash state.

The [ownership proof](../formal/channel_sign.sby) checks exclusive
SHAKE ownership, response gating, release only after the signer's
own verdict, and cancellation of an interrupted borrow. The arithmetic
cores are abstract. The default QuarcH01 controller retains a dedicated
verifier. The application cannot select a profile at runtime.

## Provisioning and ownership

* Apply cold and client reset across a rising edge. Hold the trusted
  owner, lifecycle, policy and grant signals as required by the managed
  signer. Use a valid locked policy, confirmed boot, a nonzero owner and
  explicit generation and signing permissions. A change of owner or
  policy requires revocation. Keep the application port private.
* Generate the volatile signing identity with `generate_i` on
  `generate_ready`. Once `key_valid` is set and the signer is idle,
  read the 1,952 public bytes with the synchronous public address port.
  Enrollment must authenticate this key out of band. The shared service
  exposes `public_id`, the first 32 bytes of SHAKE256 of this public key,
  with the first byte in bits 255 through 248. It captures the digest
  during key generation and outputs zero while `key_valid` is low.
  Compare the authenticated `device_id` against this value. Configure
  `pinned_signer` in the same way for the authorized peer's ML-DSA-65
  key. Never take either pin from an unverified incoming request.
  The peer must verify the device signature against its enrolled key.
  A reset or destructive signer cancellation requires reenrollment.
* Provide separate accepted samples to the X25519 random generator,
  the identity signer and the KEM service. A shared physical source must
  arbitrate requests and deliver each sample once. The channel consumes
  eight words from the [conditioned HMAC_DRBG](crypto-random.md) for
  each scalar, first word at bits 255 through 224. Session close does
  not rewind the generator. Seed and reseed quality, independent raw
  streams and startup health remain physical integration requirements.
  Any entropy alarm cancels access. Do not recover with repeated seeds.

## Cleanup signals

Use named ports for the service and its component modules. The service
exposes `kem_clean`, `exchange_clean`, `slot_clean` and `gcm_clean`
alongside the signer's `wiped` signal. These are individual idle or
cleanup levels. Revoke access and keep the clock running before sampling
them together. No single signal acknowledges full cleanup. The service
holds the channel grant low during `wipe_i`, which also resets the scalar
generator. Supply new seed material before reuse.

## Exchange

Each transfer uses a rising edge with valid and ready asserted. Keep
the offered data stable across stalls. The fixed lengths below are
part of this profile. Use the same byte order for hashing and sending.

1. Pulse `begin_exchange` on `available` with the two trusted pins and
   the peer's X25519 public key. X25519 ports use byte zero in bits
   7 through 0. Pins and SHA-256 digests are MSB first. The core captures
   these inputs and the private KEM service generates an ephemeral key.
2. Transfer 296 ML-KEM public words to the peer and 272 ciphertext words
   back. Within each 32-bit word the low byte travels first. The hash
   engine consumes the same accepted words as the KEM and peer ports.
   It computes SHA-256 over the device ID (32 bytes), public key (1,184)
   and ciphertext (1,088), in that order. Stalled words are never counted
   twice. No external digest or decapsulation result enters the service.
3. With `challenge_valid`, capture the challenge number and device X25519
   public key. Compute the transcript hash H as SHA-256 over these 144 bytes.

   | Offset | Length | Field |
   | ---: | ---: | --- |
   | 0 | 8 | ASCII QuarcH02 |
   | 8 | 8 | Device challenge counter, big endian, starting at 1 |
   | 16 | 32 | Pinned peer signer ID |
   | 48 | 32 | Device ID and KEM binding from step 2 |
   | 80 | 32 | Device X25519 public key in RFC byte order |
   | 112 | 32 | Peer X25519 public key in RFC byte order |

4. Send the peer ML-DSA public key and signature (1,952 + 3,309 bytes)
   using the proof port. Sign H with pure ML-DSA-65 and empty context.
   The [proof controller](handshake.md) checks the actual verifier's
   signer ID against the captured pin. On success it completes X25519
   agreement and supplies both private results and H to the
   [HKDF slot](session.md). A zero X25519 result fails.
5. The managed device signer signs the 40 bytes ASCII QuarcD02 followed
   by H using pure ML-DSA-65 and empty context. It checks its own signature
   before streaming 3,309 bytes on the response port. The peer must check
   the signature length, role label, transcript and enrolled identity.
6. Both parties derive the directional keys using the slot profile with
   H as transcript. For confirmation, use AES-256-GCM with empty plaintext,
   empty AAD and the full 16-byte tag. Verify the device's `finish_tag`
   with its TX key and the supplied 96-bit `finish_iv`. The device spends
   a TX serial and retains the counter across sessions. Send the reciprocal
   tag on `confirm_valid && confirm_ready` using the device RX key and
   all-zero IV. The first peer application serial must be at least one.
7. Only `connected` publishes a handle or enables application packets.
   Follow the [packet contract](session-packets.md). The peer must
   retain the device finish serial as already consumed, enforce receive
   ordering, and never deliver confirmation records as commands. Do not
   authorize an operation from an intermediate challenge or a signature
   alone. The peer can wait for an authenticated application response
   before assuming its confirmation was accepted.

## Failure and review boundaries

The default negotiation deadline is 2^26 clocks (about 2.68 seconds
at 25 MHz) for the entire exchange after admission. The signer may
take a variable number of attempts. A timeout fails closed. Set a
system budget for the chosen entropy rate, transport and signer.
Observe `failed` during negotiation.

After confirmation the same counter limits each application packet.
`PacketTimeoutBits` defaults to `TimeoutBits` (26). Both widths must
be positive. Set the packet budget above the worst-case processing
and transport time, including AAD, payload and output stalls. The
counter starts at zero on `start && ready`. It counts elapsed clocks
even when data moves. An established idle session has no deadline.

For a budget of 2^PacketTimeoutBits clocks, the last clock is reserved
for cancellation. The engine suppresses input and output transfers
during that clock and pulses `error` on expiry if the packet was still
active. A completed transfer on the preceding edge remains successful.
Discard incomplete responses and wait for `ready` after the RAM sweep.
Like `abort_op`, timeout preserves the session and spends any issued TX
serial. A receive IV can be retried only if no verified plaintext was
presented and no authenticated empty packet completed.

Reset, revocation or close cancels the session and masks packet status
even at the deadline. Keep clocks running for private memory sweeps. Closing during
a signature invokes a registered signer wipe. The service's `wiped`
output reports the signer only, not a global memory wipe acknowledgment.

This is an engineering review of a new profile. Its role separation,
pinned identities, transcript coverage, confirmation order and replay
state are explicit here for independent review. The binding uses the
context facility of [HKDF](https://www.rfc-editor.org/rfc/rfc5869.html#section-3.2).
The design reserves records under traffic keys for confirmation.
[TLS 1.3 Finished](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.4.4)
uses a separate finished key. Review the confirmation construction,
hybrid combiner, channel binding, key usage limits and state machine
before freezing any wire format. No independent protocol review,
physical entropy qualification, fault testing or side-channel
qualification has been completed. The private datapath includes
unmasked operations. The lab identity is volatile. Persistent identity,
trusted enrollment, host framing and command authorization belong to
the SE integration.

## Experimental Python host

The [host implementation](../drivers/crypto/quarc_channel.py) accepts
an enrolled ML-DSA-65 device public key, a host signing key and a blocking
transport adapter. The supervisor must already have authenticated both
identities. Keep the device pin and peer pin outside the untrusted transport.
The [simulator bridge](../tb/channel_host.py) models enrollment separately.
It checks the public key read through the synchronous enrollment port
against a fixed test pin and authorizes a fresh test host. Its Unix pipes
and simulation messages are test infrastructure only.

1. `begin` accepts a fresh host X25519 public key and returns the device
   ML-KEM public bytes. `challenge` accepts the new encapsulation and
   returns the eight-byte counter followed by the device X25519 key.
2. `authenticate` accepts the host proof and returns the device signature
   and the finish IV plus tag. The host verifies both before calling
   `confirm` with its reciprocal tag. Implement transport deadlines and
   discard the exchange on any failure. A successful send alone cannot
   establish delivery. Require an authenticated application reply.
3. `Session.seal` yields IV, ciphertext and tag concatenated in that order.
   `Session.open` consumes the same format, with AAD supplied separately.
   Both enforce the default service size limits. Use one ordered owner,
   never clone a session, and discard it on reset or loss of synchronization.
   `close` drops local cipher references. Python cannot guarantee physical
   erasure. Close the device through its separate control interface.

The [host checks](../tb/test_channel_host.py) exercise signature role
separation, invalid confirmation, replay, AAD mismatch, reserved sequence
numbers, length limits and local close. The live test uses fresh host
ML-DSA and X25519 keys and randomized encapsulation. It runs with the
26-bit negotiation deadline and requires no knowledge of device private
keys or deterministic test vectors. Device entropy is still simulated.
Blocking pipe I/O pauses simulated time, so this test does not measure
real transport latency. The bridge enforces a 300-second wall-clock limit.

## Reproduction

```sh
make -j1 check-channel-host
make -j1 check-channel-peer SIM=verilator
make -j1 formal-x25519 formal-channel_sign formal-channel_kem formal-channel formal-handshake formal-session formal-session_packets formal-gcm formal-gcm_packets
make -j1 area-channel-service timing-channel-service
```

The [bench](../tb/tb_channel.sv) uses deterministic public test sources,
a four-block packet RAM, a 23-bit negotiation timer and a 10-bit packet budget. The
[reference peer](../scripts/channel_peer.py) uses Python cryptography
(tested with 51.0.1) and the generated private KEM fixture. It re-derives
the KEM, signing and X25519 test keys and verifies the device signature
captured from RTL. It also checks both confirmation values and generates
the encrypted command. After the RTL decrypts `ping`, the bench requests
a reply with an incorrect handle. It checks rejection before requesting
`pong` with the valid handle. The first application TX serial must still
be one. The peer authenticates and decrypts the reply under the device
TX key. The test capture `build/channel-reply.hex` contains the 12-byte
IV, four ciphertext bytes and the 16-byte tag in hex. This fixture
does not define host framing. To recheck the captured exchange run

```sh
python3 scripts/channel_peer.py --response build/channel.bin --reply build/channel-reply.hex
```

Running the script without arguments replaces the public test fixture
with a fresh randomized peer signature.

The [channel proof](../formal/channel.sby) abstracts the private engines
and checks the controller's transfer conditions, authorization gates,
completion sequence, timeout and scalar clearing. Separate proofs cover
the peer gate, key slot, replay floor, authenticated release and transmit
allocator. These control proofs do not establish cryptographic security.

The [adapter proof](../formal/channel_kem.sby) models arbitrary private
KEM responses. A result requires exactly 296 public and 272 ciphertext
transfers, followed by completion. It checks stalled public words and
isolation after enable loss. The top holds enable low during cold reset.

The eight deterministic full-service Verilator runs covered bidirectional traffic, a one-bit error in the peer confirmation tag,
interruption during peer verification, policy revocation immediately after
handshake capture, cancellation during device signing
and a peer stalled on its first public word. A separate deadline run
checks idle time, missing ciphertext, retry, stalled plaintext, replay,
TX serial consumption, explicit abort, last-edge completion and teardown on expiry.
A policy fault while verified plaintext is stalled must immediately
mask the application interface, clear traffic keys on the next edge and
erase the four-block test RAM. Removing the fault must leave the session
closed. The successful run took 6,613,750 clocks (264.55 ms at 25 MHz)
including identity generation, test stalls, a command, handle rejection,
an encrypted reply and grant withdrawal. This is one deterministic test
case. Signing time varies.

## ECP5 integration measurements

These routing results predate the public key identifier output.

**The service with the packet watchdog passed 25 MHz at 28.69 MHz**
with +5.14 ns setup slack in an out-of-context ECP5-85K route.
Placement estimated 20.69 MHz. Router2 finished on pass 72 with zero
overused wires and zero architecture failures. The 34.86 ns routed
critical path runs from the private signer's phase register to the
handshake peer-coordinate clock enable, with 3.36 ns of logic and
31.50 ns of routing delay. Yosys 0.72+34 (f91aacab1) and
nextpnr-ecp5 0.11.1-218-g0989c9d4 produced this single-seed result.
Board timing, physical validation and integration with the SE remain open.

The complete service uses a default 4 KiB packet quarantine and 26-bit
deadline. The measurement includes the volatile ML-KEM key store,
managed identity generation and signing, peer verification, X25519,
random generators, transcript hashes, traffic slot, AES-GCM and control.
It excludes physical entropy sources, policy storage, transport,
application logic, processor, firmware and board I/O.

| ECP5-85K build | TRELLIS_COMB | TRELLIS_FF | DP16KD | MULT18X18D |
| --- | ---: | ---: | ---: | ---: |
| Dedicated peer verifier, parallel SHAKE | 85,270 | 36,159 | 71 | 30 |
| Shared verifier and lane-serial SHAKE | 71,547 | 31,385 | 63 | 26 |
| Also sharing SHA-256 | 68,139 | 29,833 | 63 | 26 |
| Plus 17-bit X25519 | 61,626 | 28,552 | 63 | 26 |
| Separate exchange authorization | 62,946 | 28,552 | 63 | 26 |
| **Plus application packet watchdog** | **63,007** | **28,553** | **63** | **26** |
| Available | 83,640 | 83,640 | 208 | 156 |

The first run exceeded capacity by 1,630 logic cells. Verifier sharing
and lane-serial SHAKE saved 13,723 cells. Sharing SHA-256 saved another
3,408 and left 15,501 free after packing. The five service simulations
retained the same cycle counts across the SHA-256 change.

The [17-bit X25519 implementation](x25519.md#datapath) saved 6,513 more
logic cells and 1,281 flip-flops in the service, leaving 22,014 logic
cells free after packing. The integrated savings differ from the
standalone figures because logic mapping depends on the surrounding design.

The timing target uses CABGA381 speed grade 6,
seed 1, HeAP beta 0.55, parallel refinement and router2 alternate weights.
The separate `timing-channel` target excludes the KEM and managed signer
and uses the dedicated peer verifier.

### Placement and routing history

The earlier 68,139-cell build reached legal placement
and finished 42 refinement iterations. The estimated post-placement
frequency was 21.78 MHz. Routing started with 3,653 overused wires,
reached a minimum of 903 on pass 14 and still had 1,373 on pass 74.
We stopped that run after 60 passes without a new minimum.

The 61,626-cell build completed placement at an estimated **19.92 MHz**.
The saved SDF agrees with the placer. Its longest path takes 50.203 ns,
including 40.400 ns of estimated interconnect. It starts at the signer's
packet RAM output, passes through the signer fault and key-valid logic,
and ends at the handshake secret register clock enable. The same RAM
output starts the longest path to each of 3,214 setup pins above 40 ns.

Filtering RAM launches from the diagnostic reveals a 49.347 ns path
from the private signer's position counter through the same key-valid
logic to the same enable. Filtering all signer launches still leaves
a 41.476 ns path from the handshake phase register. These filters help
locate shared logic. All paths remain subject to the 40 ns constraint.

The separate signer authorization for the exchange raised packed logic
use to **62,946 cells** (+1,320), with 28,552 flip-flops, 63 block RAMs
and 26 DSPs. The same placement settings produced an estimate of
**26.45 MHz**. None of the 84,415 clocked setup pins exceeded 40 ns.
The longest path to the handshake secret clock enables fell from
50.203 to 37.610 ns. The longest estimated path runs from a signer
phase register to a KEM comparison register and takes 37.806 ns,
including 34.320 ns of estimated interconnect. These are placement
estimates for one seed. That build routed at 30.95 MHz (+7.69 ns).
Reusing the negotiation counter for the packet deadline added one
flip-flop and 61 combinational cells in the subsequent build.

Reproduce the placement and handshake diagnostic with

```sh
make -j1 path-channel-service
python3 scripts/placement_path.py build/channel-service-placed.sdf build/channel-service-placement.log --budget-ps 40000 --endpoint 'core[.]handshake[.]secret.*[/]CE'
```

The build saves placement, estimated SDF and the placement log.
`make -j1 timing-channel-service` routes from that checkpoint and
collects congestion maps. Only a completed route establishes routed timing.
